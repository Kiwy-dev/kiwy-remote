import AppKit
import WebRTC

final class Receiver:NSObject, RTCPeerConnectionDelegate {
    static let factory:RTCPeerConnectionFactory = {
        RTCInitializeSSL()
        let f=RTCPeerConnectionFactory(encoderFactory:nil,decoderFactory:RTCVideoDecoderFactoryH264())
        let opts=RTCPeerConnectionFactoryOptions()
        opts.ignoreVPNNetworkAdapter=false
        f.setOptions(opts)
        return f
    }()
    let sink:RTCVideoRenderer
    init(_ renderer:RTCVideoRenderer){sink=renderer}
    func peerConnection(_ pc:RTCPeerConnection,didAdd r:RTCRtpReceiver,streams:[RTCMediaStream]){
        (r.track as? RTCVideoTrack)?.add(sink)
    }
    func peerConnection(_ pc:RTCPeerConnection,didChange state:RTCSignalingState){}
    func peerConnection(_ pc:RTCPeerConnection,didChange state:RTCIceGatheringState){}
    func peerConnection(_ pc:RTCPeerConnection,didChange state:RTCIceConnectionState){}
    func peerConnection(_ pc:RTCPeerConnection,didAdd stream:RTCMediaStream){}
    func peerConnection(_ pc:RTCPeerConnection,didRemove stream:RTCMediaStream){}
    func peerConnectionShouldNegotiate(_ pc:RTCPeerConnection){}
    func peerConnection(_ pc:RTCPeerConnection,didGenerate candidate:RTCIceCandidate){}
    func peerConnection(_ pc:RTCPeerConnection,didRemove candidates:[RTCIceCandidate]){}
    func peerConnection(_ pc:RTCPeerConnection,didOpen channel:RTCDataChannel){}
}

final class Controls:NSView, RTCVideoViewDelegate {
    var input:RTCDataChannel?
    private var size=CGSize.zero
    private var sequence:UInt32=0
    override var acceptsFirstResponder:Bool {true}
    nonisolated func videoView(_ videoView: RTCVideoRenderer, didChangeVideoSize size: CGSize) {
        DispatchQueue.main.async { [weak self] in self?.size=size }
    }
    private func mods(_ event:NSEvent)->UInt8 {
        var flags:UInt8=0
        if event.modifierFlags.contains(.shift){flags |= 1}
        if event.modifierFlags.contains(.control){flags |= 2}
        if event.modifierFlags.contains(.option){flags |= 4}
        if event.modifierFlags.contains(.command){flags |= 8}
        return flags
    }
    private func send(_ data:Data){
        guard let input,input.readyState == .open else {return}
        input.sendData(RTCDataBuffer(data:data,isBinary:true))
    }
    private func mouse(_ event:NSEvent,_ type:UInt8){
        guard size.width>0,size.height>0 else{return}
        let p=convert(event.locationInWindow,from:nil)
        let scale=min(bounds.width/size.width,bounds.height/size.height)
        guard scale>0 else{return}
        let x=(p.x-bounds.midX)/(size.width*scale)+0.5
        let y=0.5-(p.y-bounds.midY)/(size.height*scale)
        if type != 3 && !(0...1).contains(x) || type != 3 && !(0...1).contains(y){return}
        var data=Data([type,mods(event)])
        if type==2 || type==3 {data.append(event.buttonNumber==1 ? 2:0)}
        if type==4 {data.append(3)}
        func append<T:FixedWidthInteger>(_ v:T){withUnsafeBytes(of:v.littleEndian){data.append(contentsOf:$0)}}
        append(UInt16(max(0,min(1,x))*65535));append(UInt16(max(0,min(1,y))*65535))
        if type==4 {
            append(Float(-event.scrollingDeltaX).bitPattern);append(Float(-event.scrollingDeltaY).bitPattern)
        }else{sequence &+= 1;append(sequence)}
        send(data)
    }
    override func mouseDown(with e:NSEvent){mouse(e,2)}
    override func mouseUp(with e:NSEvent){mouse(e,3)}
    override func rightMouseDown(with e:NSEvent){mouse(e,2)}
    override func rightMouseUp(with e:NSEvent){mouse(e,3)}
    override func mouseMoved(with e:NSEvent){mouse(e,1)}
    override func mouseDragged(with e:NSEvent){mouse(e,1)}
    override func scrollWheel(with e:NSEvent){mouse(e,4)}
    private func key(_ e:NSEvent,_ type:UInt8){
        let special:[UInt16:String]=[36:"Enter",48:"Tab",49:"Space",51:"Backspace",53:"Escape",123:"ArrowLeft",124:"ArrowRight",125:"ArrowDown",126:"ArrowUp"]
        var code=special[e.keyCode]
        if code == nil,let c=e.charactersIgnoringModifiers?.uppercased(),c.count==1 {
            if "ABCDEFGHIJKLMNOPQRSTUVWXYZ".contains(c){code="Key"+c}
            if "0123456789".contains(c){code="Digit"+c}
        }
        guard let code else{return}
        send(Data([type,mods(e),e.isARepeat ? 1:0,UInt8(code.utf8.count)])+Data(code.utf8))
    }
    override func keyDown(with e:NSEvent){key(e,5)}
    override func keyUp(with e:NSEvent){key(e,6)}
}

@MainActor final class DesktopWindow:NSObject,NSWindowDelegate {
    private let api:PrivateEndpoint
    private let window:NSWindow
    private let view=RTCMTLNSVideoView(frame:.zero)
    private let controls=Controls()
    private var receiver:Receiver?
    private var peer:RTCPeerConnection?
    private var session:String?
    private var closed=false
    private var muted=false
    private var transfers:Transfers?
    init(title:String,api:PrivateEndpoint){
        self.api=api
        window=NSWindow(contentRect:NSRect(x:0,y:0,width:960,height:600),
            styleMask:[.titled,.closable,.resizable,.miniaturizable],backing:.buffered,defer:false)
        super.init()
        window.title=title
        window.backgroundColor = .black
        window.isReleasedWhenClosed=false;window.delegate=self
        window.acceptsMouseMovedEvents=true
        let canvas=window.contentView!
        for v in [view as NSView,controls as NSView] {
            v.frame=canvas.bounds;v.autoresizingMask=[.width,.height];canvas.addSubview(v)
        }
        view.delegate=controls
        let audio=NSButton(title:"Silenciar",target:self,action:#selector(toggleAudio(_:)))
        audio.frame=NSRect(x:0,y:0,width:102,height:26)
        let accessory=NSTitlebarAccessoryViewController()
        accessory.view=audio;accessory.layoutAttribute = .right
        window.addTitlebarAccessoryViewController(accessory)
        transfers=Transfers(api,window)
        window.center()
    }
    @objc private func toggleAudio(_ button:NSButton){
        muted.toggle()
        for receiver in peer?.receivers ?? [] { (receiver.track as? RTCAudioTrack)?.isEnabled = !muted }
        button.title=muted ? "Oír audio":"Silenciar"
    }
    func connect(display:String)async throws{
        let config=RTCConfiguration();config.sdpSemantics = .unifiedPlan
        let constraints=RTCMediaConstraints(mandatoryConstraints:nil,optionalConstraints:nil)
        let target=Receiver(view);receiver=target
        guard let pc=Receiver.factory.peerConnection(with:config,constraints:constraints,delegate:target) else{
            throw AlertMessage("WebRTC no está disponible.")
        }
        peer=pc
        let video=RTCRtpTransceiverInit();video.direction = .recvOnly
        guard pc.addTransceiver(of:.video,init:video) != nil,
            let channel=pc.dataChannel(forLabel:"input",configuration:RTCDataChannelConfiguration())
            else{throw AlertMessage("No se pudo preparar el visor.")}
        let audio=RTCRtpTransceiverInit();audio.direction = .recvOnly
        let receivesAudio=pc.addTransceiver(of:.audio,init:audio) != nil
        controls.input=channel;channel.delegate=transfers
        let offer=try await pc.offer(for:constraints)
        try await pc.setLocalDescription(offer)
        let reply:Answer=try await api.request("api/offer",["sdp":offer.sdp,"displayID":display,
            "fps":30,"codec":"H264","audio":receivesAudio,"showCursor":true,"maxWidth":1920,"maxHeight":1080])
        session=reply.sessionID
        guard !closed else {releaseSession();return}
        try await pc.setRemoteDescription(RTCSessionDescription(type:.answer,sdp:reply.sdp))
        if !closed {window.makeKeyAndOrderFront(nil);window.makeFirstResponder(controls)}
    }
    func windowWillClose(_ notification: Notification){stop();KiwyHomeController.hideDockWhenIdle()}
    func close(){stop();window.close()}
    private func releaseSession(){
        if let session {
            self.session=nil
            Task { [api] in let _:Empty?=try? await api.request("api/sessions/"+session,delete:true) }
        }
    }
    private func stop(){
        transfers?.cancel();controls.input?.delegate=nil
        closed=true;controls.input?.close();controls.input=nil;peer?.close();peer=nil;receiver=nil
        releaseSession()
    }
}
