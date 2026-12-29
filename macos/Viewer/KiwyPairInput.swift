import AppKit
import WebRTC

/// The application wires only PlatformInputSession.handleDirect and releaseHeld.
/// The media target has no dependency on remote unlock or its privileged service.
@MainActor public struct KiwyPairInput {
    public static var make: ((CGDirectDisplayID)->KiwyPairInput)?
    let receive:(Data)->Void
    let release:()->Void
    public init(receive:@escaping(Data)->Void,release:@escaping()->Void) {
        self.receive=receive
        self.release=release
    }
}

struct InputEnvelope {
    enum Action:Equatable {case release, pointer(Data), keys(Data)}
    private var lastPoint:Data?
    mutating func decode(_ data:Data,binary:Bool)->Action? {
        guard !data.isEmpty,data.count<=8192 else{return nil}
        if !binary {
            guard let body=try? JSONSerialization.jsonObject(with:data) as? [String:Any] else{return nil}
            switch body["type"] as? String {
            case "release" where body.count==1:
                lastPoint=nil
                return .release
            case "text" where body.count==2:
                guard let text=body["text"] as? String,!text.isEmpty,text.utf8.count<=2048,
                      !text.utf8.contains(0),let packet=try? JSONSerialization.data(withJSONObject:["type":"text","text":text]) else{return nil}
                return .keys(packet)
            default:return nil
            }
        }
        let packet=Data(data)
        guard packet.count>=2,packet[1]<=31 else{return nil}
        switch packet[0] {
        case 1 where packet.count==10:
            lastPoint=packet.subdata(in:2..<6)
        case 2,3:
            guard packet.count==11,packet[2]<=4 else{return nil}
            lastPoint=packet.subdata(in:3..<7)
        case 4 where packet.count==15:
            guard packet[2]<=3 else{return nil}
            for offset in [7,11] {
                let bits=packet.withUnsafeBytes { $0.loadUnaligned(fromByteOffset:offset,as:UInt32.self) }
                let delta=Float(bitPattern:UInt32(littleEndian:bits))
                guard delta.isFinite,abs(delta)<=10000 else{return nil}
            }
            // Never let a scroll fall through to the pointer on a different display.
            if packet[2]&2==0 {
                guard let lastPoint else{return nil}
                var fixed=packet
                fixed[2] |= 2
                fixed.replaceSubrange(3..<7,with:lastPoint)
                return .pointer(fixed)
            }
            lastPoint=packet.subdata(in:3..<7)
        case 5,6:
            guard (5...44).contains(packet.count),packet[2]<=1,Int(packet[3])==packet.count-4,
                  packet.dropFirst(4).allSatisfy({ (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) }) else{return nil}
            return .keys(packet)
        default:return nil
        }
        return .pointer(packet)
    }
}

/// WebRTC callbacks arrive on the signaling queue. Main queue delivery preserves
/// input order, and the session checks the channel identity again before use.
final class PairDataDelegate:NSObject,RTCDataChannelDelegate {
    let event:@MainActor (RTCDataChannel,RTCDataBuffer?)->Void
    init(_ event:@escaping @MainActor (RTCDataChannel,RTCDataBuffer?)->Void){self.event=event}
    func dataChannelDidChangeState(_ channel:RTCDataChannel) {
        DispatchQueue.main.async { [event] in event(channel,nil) }
    }
    func dataChannel(_ channel:RTCDataChannel,didReceiveMessageWith buffer:RTCDataBuffer) {
        guard buffer.data.count<=8192 else{return}
        let sent=ProcessInfo.processInfo.systemUptime
        DispatchQueue.main.async { [event] in
            if ProcessInfo.processInfo.systemUptime-sent>1 {channel.close();event(channel,nil)}
            else {event(channel,buffer)}
        }
    }
}

// A nonzero remote size alone does not prove that the viewer can see a frame.
private final class PairVideoSink:NSObject,RTCVideoRenderer {
    private let renderer:RTCVideoRenderer
    private let lock=NSLock()
    private var last:TimeInterval?
    init(_ renderer:RTCVideoRenderer){self.renderer=renderer}
    func setSize(_ size:CGSize){renderer.setSize(size)}
    func renderFrame(_ frame:RTCVideoFrame?) {
        lock.lock()
        last=frame==nil ? nil:ProcessInfo.processInfo.systemUptime
        lock.unlock()
        renderer.renderFrame(frame)
    }
    func recent(_ now:TimeInterval)->Bool {
        lock.lock();defer{lock.unlock()}
        guard let last else{return false}
        return now-last<8
    }
}

@MainActor
final class PairRemoteSurface:NSView {
    private let renderer=RTCMTLNSVideoView(frame:.zero)
    private lazy var sink=PairVideoSink(renderer)
    private let controls=Controls()
    private let action=NSButton(title:"Controlar",target:nil,action:nil)
    private let track:RTCVideoTrack
    private weak var handoff:RTCDataChannel?
    private var hasPicture=false
    private var observer:NSObjectProtocol?
    private var changedMovement=false

    init(_ track:RTCVideoTrack,frame:NSRect) {
        self.track=track
        super.init(frame:frame)
        autoresizingMask=[.width,.height]
        wantsLayer=true
        layer?.backgroundColor=NSColor.black.cgColor
        controls.setAccessibilityElement(true)
        controls.setAccessibilityRole(.group)
        controls.setAccessibilityLabel("Pantalla compartida")
        controls.setAccessibilityHelp("Pulsa "+controls.releaseName+" para volver a los controles de Kiwy.")
        controls.firstPicture={ [weak self] in self?.updatePicture();self?.needsLayout=true }
        controls.releaseToToolbar={ [weak self] in self?.release() }
        action.target=self;action.action = #selector(focus)
        for item in [renderer as NSView,controls as NSView,action as NSView] {addSubview(item)}
        renderer.delegate=controls
        track.add(sink)
        refresh()
    }
    required init?(coder:NSCoder){nil}
    override func viewWillMove(toWindow newWindow:NSWindow?) {
        if let window,window !== newWindow {
            release()
            if changedMovement {window.acceptsMouseMovedEvents=false;changedMovement=false}
        }
        super.viewWillMove(toWindow:newWindow)
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let observer {NotificationCenter.default.removeObserver(observer);self.observer=nil}
        if let window {
            if !window.acceptsMouseMovedEvents {window.acceptsMouseMovedEvents=true;changedMovement=true}
            observer=NotificationCenter.default.addObserver(forName:NSWindow.didResignKeyNotification,object:window,queue:.main) { [weak self] _ in
                MainActor.assumeIsolated {self?.release()}
            }
        }
    }
    static func fit(_ image:CGSize,inside area:CGRect)->CGRect {
        guard image.width>0,image.height>0,!area.isEmpty else{return area}
        let scale=min(area.width/image.width,area.height/image.height)
        let width=image.width*scale,height=image.height*scale
        return CGRect(x:area.midX-width/2,y:area.midY-height/2,width:width,height:height)
    }
    override func layout() {
        super.layout()
        let bottom:CGFloat=action.isHidden ? 0:34
        let area=NSRect(x:0,y:bottom,width:bounds.width,height:max(0,bounds.height-bottom))
        let video=Self.fit(controls.size,inside:area)
        renderer.frame=video;controls.frame=video
        action.frame=NSRect(x:0,y:0,width:bounds.width,height:30)
    }
    func updatePicture(now:TimeInterval=ProcessInfo.processInfo.systemUptime) {
        let ready=controls.size.width>0 && controls.size.height>0 && sink.recent(now)
        guard hasPicture != ready else{return}
        if !ready {release()}
        hasPicture=ready
        refresh()
    }
    func setChannel(_ channel:RTCDataChannel?) {
        if channel==nil {release()}
        handoff=channel
        refresh()
    }
    private func refresh() {
        let enabled=hasPicture && handoff?.readyState == .open
        controls.inputReady=enabled
        controls.input=enabled ? handoff:nil
        controls.isHidden = !enabled
        action.isHidden = handoff==nil
        action.isEnabled = enabled
        action.title=enabled ? "Controlar pantalla · "+controls.releaseName+" para volver":"Entrada en pausa · Esperando imagen"
        needsLayout=true
    }
    @objc private func focus(){if controls.inputReady {window?.makeFirstResponder(controls)}}
    private func release() {
        controls.clearKeys()
        if handoff?.readyState == .open {
            handoff?.sendData(RTCDataBuffer(data:Data(#"{"type":"release"}"#.utf8),isBinary:false))
        }
        if window?.firstResponder===controls {window?.makeFirstResponder(action)}
    }
    func close() {
        setChannel(nil)
        renderer.delegate=nil
        track.remove(sink)
        removeFromSuperview()
    }
    deinit {if let observer {NotificationCenter.default.removeObserver(observer)}}
}
