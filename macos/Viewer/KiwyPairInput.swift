import AppKit
import MetalKit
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
    private var requested:(UUID,@MainActor(RTCVideoFrame?)->Void)?
    func next(_ callback:@escaping @MainActor(RTCVideoFrame?)->Void) {
        let id=UUID()
        lock.lock()
        if requested != nil {lock.unlock();DispatchQueue.main.async {callback(nil)};return}
        requested=(id,callback)
        lock.unlock()
        DispatchQueue.main.asyncAfter(deadline:.now()+6){[weak self] in
            guard let self else{return}
            self.lock.lock()
            let expired=self.requested?.0==id
            if expired {self.requested=nil}
            self.lock.unlock()
            if expired {callback(nil)}
        }
    }
    init(_ renderer:RTCVideoRenderer){self.renderer=renderer}
    func setSize(_ size:CGSize){renderer.setSize(size)}
    func renderFrame(_ frame:RTCVideoFrame?) {
        lock.lock()
        last=frame==nil ? nil:ProcessInfo.processInfo.systemUptime
        let oneShot=requested?.1
        requested=nil
        lock.unlock()
        renderer.renderFrame(frame)
        if let oneShot {DispatchQueue.main.async {oneShot(frame)}}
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

    init(_ track:RTCVideoTrack,frame:NSRect,touchOnly:Bool=false) {
        self.track=track
        super.init(frame:frame)
        autoresizingMask=[.width,.height]
        wantsLayer=true
        layer?.backgroundColor=NSColor.black.cgColor
        controls.touchOnly=touchOnly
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
    // The bundled WebRTC renderer creates a 30 fps Metal view. Only tune
    // the drawing loop, leaving the physical display mode untouched.
    func tuneRendering(_ limit:Int) {
        for case let view as MTKView in renderer.subviews where view.preferredFramesPerSecond != limit {
            view.preferredFramesPerSecond=limit
        }
    }
    func updatePicture(now:TimeInterval=ProcessInfo.processInfo.systemUptime) {
        let ready=controls.size.width>0 && controls.size.height>0 && sink.recent(now)
        guard hasPicture != ready else{return}
        if !ready {release()}
        hasPicture=ready
        refresh()
    }
    // One decoded remote frame, never a capture of the local desktop.
    func thumbnail(_ callback:@escaping @MainActor(Data?)->Void) {
        guard hasPicture,window?.isVisible==true else{callback(nil);return}
        sink.next { [weak self] frame in
            guard let self,self.hasPicture,self.window?.isVisible==true,let frame else{callback(nil);return}
            callback(Self.thumbnailJPEG(frame))
        }
    }
    static func thumbnailJPEG(_ frame:RTCVideoFrame)->Data? {
        let buffer=frame.buffer.toI420()
        let w=Int(buffer.width),h=Int(buffer.height)
        guard (1...16384).contains(w),(1...16384).contains(h) else{return nil}
        let rotation=frame.rotation.rawValue
        let turn=rotation==90 || rotation==270
        let scale=min(1,240.0/Double(max(w,h)))
        let width=max(1,Int(Double(turn ? h:w)*scale))
        let height=max(1,Int(Double(turn ? w:h)*scale))
        guard let image=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:width,pixelsHigh:height,
              bitsPerSample:8,samplesPerPixel:3,hasAlpha:false,isPlanar:false,colorSpaceName:.deviceRGB,
              bytesPerRow:width*3,bitsPerPixel:24),let pixels=image.bitmapData else{return nil}
        for y in 0..<height {
            for x in 0..<width {
                let u=(turn ? y:x)*w/(turn ? height:width)
                let v=(turn ? x:y)*h/(turn ? width:height)
                let sx=(rotation==180 || rotation==270) ? w-1-u:u
                let sy=(rotation==90 || rotation==180) ? h-1-v:v
                let luma=Int(buffer.dataY[sy*Int(buffer.strideY)+sx])-16
                let cb=Int(buffer.dataU[sy/2*Int(buffer.strideU)+sx/2])-128
                let cr=Int(buffer.dataV[sy/2*Int(buffer.strideV)+sx/2])-128
                let base=298*luma+128
                let offset=y*image.bytesPerRow+x*3
                pixels[offset]=UInt8(clamping:(base+409*cr)>>8)
                pixels[offset+1]=UInt8(clamping:(base-100*cb-208*cr)>>8)
                pixels[offset+2]=UInt8(clamping:(base+516*cb)>>8)
            }
        }
        return image.representation(using:.jpeg,properties:[.compressionFactor:0.68])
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
