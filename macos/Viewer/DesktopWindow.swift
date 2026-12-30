import AppKit
import WebRTC

final class Receiver:NSObject, RTCPeerConnectionDelegate, RTCVideoRenderer {
    static let factory:RTCPeerConnectionFactory = {
        KiwyVideoRuntime.initialize()
        let f=RTCPeerConnectionFactory(encoderFactory:nil,decoderFactory:RTCVideoDecoderFactoryH264())
        let opts=RTCPeerConnectionFactoryOptions()
        opts.ignoreVPNNetworkAdapter=false
        f.setOptions(opts)
        return f
    }()
    // Each connection owns its renderer. Delayed frames from previous peers never
    // unlock control in the new session.
    private let lock = NSLock()
    private var last: TimeInterval?
    var latest: TimeInterval? { lock.lock(); defer {lock.unlock()}; return last }
    func setSize(_ size: CGSize) { sink.setSize(size) }
    func renderFrame(_ frame: RTCVideoFrame?) {
        if frame != nil { lock.lock(); last=ProcessInfo.processInfo.systemUptime; lock.unlock() }
        sink.renderFrame(frame)
    }
    var onChange: (() -> Void)?
    let sink:RTCVideoRenderer
    init(_ renderer:RTCVideoRenderer){sink=renderer}
    func peerConnection(_ pc:RTCPeerConnection,didAdd r:RTCRtpReceiver,streams:[RTCMediaStream]){
        (r.track as? RTCVideoTrack)?.add(self)
    }
    func peerConnection(_ pc:RTCPeerConnection,didChange state:RTCSignalingState){}
    func peerConnection(_ pc:RTCPeerConnection,didChange state:RTCIceGatheringState){}
    func peerConnection(_ pc:RTCPeerConnection,didChange state:RTCIceConnectionState){onChange?()}
    func peerConnection(_ pc:RTCPeerConnection,didAdd stream:RTCMediaStream){}
    func peerConnection(_ pc:RTCPeerConnection,didRemove stream:RTCMediaStream){}
    func peerConnectionShouldNegotiate(_ pc:RTCPeerConnection){}
    func peerConnection(_ pc:RTCPeerConnection,didGenerate candidate:RTCIceCandidate){}
    func peerConnection(_ pc:RTCPeerConnection,didRemove candidates:[RTCIceCandidate]){}
    func peerConnection(_ pc:RTCPeerConnection,didOpen channel:RTCDataChannel){}
}

@MainActor final class DesktopWindow:NSObject,NSWindowDelegate {
    private let api: PrivateEndpoint
    private let window: NSWindow
    private var view: RTCMTLNSVideoView?
    private let controls=Controls()
    private let bar: SessionBar
    private let displays=NSPopUpButton()
    private let quality=NSPopUpButton()
    private let retry=NSButton(title:"Reintentar",target:nil,action:nil)
    private let audio=NSButton(title:"Silenciar",target:nil,action:nil)
    private var receiver: Receiver?
    private var peer: RTCPeerConnection?
    private var session: String?
    private var closed=false
    private var muted=false
    private var transfers: Transfers?
    private let windows: Bool
    private let key: String
    private var status: DesktopStatus
    private var monitor: Task<Void,Never>?
    private var attempt: Task<Void,Never>?
    private var checking=false
    private var checkingFrames=false
    private var epoch=0
    private var retries=0
    private var health=SessionHealth(start:0)
    private var sound=SoundMeter()
    private var negotiated=false
    private var connectedAt: TimeInterval?
    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
    private var profile: StreamProfile { StreamProfile(rawValue:quality.titleOfSelectedItem ?? "") ?? .automatic }
    private var current: DesktopStatus.Display? {
        status.selection(UserDefaults.standard.string(forKey:key+".display"))
    }

    init(title:String,api:PrivateEndpoint,windows:Bool,status:DesktopStatus) {
        self.api=api
        self.windows=windows
        self.status=status
        key="KiwyViewer."+(api.url.host ?? title)
        window=NSWindow(contentRect:NSRect(x:0,y:0,width:1040,height:670),
            styleMask:[.titled,.closable,.resizable,.miniaturizable],backing:.buffered,defer:false)
        bar=SessionBar(window,canvas:controls,title:title)
        super.init()
        window.title=title+" · Asistencia"
        window.backgroundColor = .black
        window.isReleasedWhenClosed=false
        window.delegate=self
        window.acceptsMouseMovedEvents=true
        controls.translateCommand=windows && UserDefaults.standard.bool(forKey:"KiwyMapCommand")
        bar.fit(controls)
        audio.target=self; audio.action = #selector(toggleAudio)
        bar.add(audio)
        transfers=Transfers(api,window)
        if let transfers { bar.add(transfers.menu) }
        displays.setAccessibilityLabel("Pantalla remota")
        displays.widthAnchor.constraint(equalToConstant:155).isActive=true
        displays.target=self; displays.action = #selector(changeDisplay)
        bar.add(displays)
        quality.setAccessibilityLabel("Calidad de video")
        quality.addItems(withTitles:StreamProfile.allCases.map(\.rawValue))
        quality.selectItem(withTitle:UserDefaults.standard.string(forKey:key+".quality") ?? StreamProfile.automatic.rawValue)
        quality.target=self; quality.action = #selector(changeQuality)
        bar.add(quality)
        retry.target=self; retry.action = #selector(restart)
        bar.add(retry);retry.isHidden=true
        window.contentMinSize=NSSize(width:970,height:360)
        populate()
        window.center()
    }
    private func populate() {
        displays.removeAllItems()
        for display in status.displays {
            displays.addItem(withTitle:display.label)
            displays.lastItem?.representedObject=display.id
        }
        if let current, let index=status.displays.firstIndex(of:current) {
            displays.selectItem(at:index); displays.toolTip=current.label
        }
    }
    @objc private func toggleAudio() {
        muted.toggle()
        applyAudio()
    }
    private func applyAudio() {
        for receiver in peer?.receivers ?? [] { (receiver.track as? RTCAudioTrack)?.isEnabled = !muted }
        audio.title=muted ? "Oír audio":"Silenciar"
        bar.audioStatus.stringValue=muted ? "Silenciado" : (negotiated ? "Comprobando audio…" : "Sin audio del anfitrión")
    }
    @objc private func changeDisplay() {
        guard let selected=displays.selectedItem?.representedObject as? String else{return}
        UserDefaults.standard.set(selected,forKey:key+".display")
        restart()
    }
    @objc private func changeQuality() {
        UserDefaults.standard.set(profile.rawValue,forKey:key+".quality")
        restart()
    }
    func start() {
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(controls)
        restart()
    }
    @objc private func restart() { retries=0; begin() }
    private func begin() {
        guard !closed else{return}
        clearPeer()
        let stamp=epoch
        retry.isHidden=true
        displays.isEnabled=false; quality.isEnabled=false
        bar.report(retries == 0 ? "Conectando…" : "Reconectando · intento \(retries) de 3…")
        attempt=Task {
            do {
                if retries>0 { try await Task.sleep(nanoseconds:UInt64(1 << retries)*1_000_000_000) }
                guard stamp==epoch else{return}
                let latest:DesktopStatus=try await api.request("api/status")
                guard stamp==epoch else{return}
                status=latest
                if let issue=latest.problem(windows:windows) { return fail(issue) }
                let previouslySelected=UserDefaults.standard.string(forKey:key+".display")
                guard let display=current else{return fail("No hay pantallas disponibles.")}
                if let preferred=previouslySelected,preferred != display.id {
                    UserDefaults.standard.set(display.id,forKey:key+".display")
                    bar.report("La pantalla anterior se desconectó. Usando \(display.label).")
                }
                populate()
                try await connect(display,epoch:stamp)
            } catch {
                if stamp==epoch {
                    if error is URLError { recover() }
                    else { fail(error.localizedDescription) }
                }
            }
        }
    }
    private func connect(_ display: DesktopStatus.Display,epoch stamp:Int) async throws {
        let config=RTCConfiguration();config.sdpSemantics = .unifiedPlan
        let constraints=RTCMediaConstraints(mandatoryConstraints:nil,optionalConstraints:nil)
        let renderer=RTCMTLNSVideoView(frame:.zero)
        renderer.delegate=controls
        view=renderer
        bar.fit(renderer,below:controls)
        let target=Receiver(renderer);receiver=target
        target.onChange = { [weak self] in
            Task { @MainActor in
                guard let self,self.epoch==stamp,self.monitor != nil else{return}
                self.check()
            }
        }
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
        controls.input=channel
        let offer=try await pc.offer(for:constraints)
        try await pc.setLocalDescription(offer)
        guard stamp==epoch else{return}
        var parameters=profile.parameters(portrait:display.portrait,degraded:retries>0)
        parameters["sdp"]=offer.sdp; parameters["displayID"]=display.id
        parameters["audio"]=receivesAudio; parameters["showCursor"]=true
        // Let a late answer complete so its server session can always be released.
        let pending=Task { [api] () -> Answer in try await api.request("api/offer",parameters) }
        let reply=try await pending.value
        guard stamp==epoch else{return releaseSession(reply.sessionID)}
        session=reply.sessionID
        try await pc.setRemoteDescription(RTCSessionDescription(type:.answer,sdp:reply.sdp))
        guard stamp==epoch else{return}
        negotiated=reply.sdp.split(separator:"\n").contains { $0.hasPrefix("m=audio ") && !$0.hasPrefix("m=audio 0 ") }
        applyAudio()
        health=SessionHealth(start:now)
        connectedAt=nil
        monitor=Task { [weak self] in
            var counter=0
            while !Task.isCancelled {
                guard self?.epoch==stamp else{return}
                self?.check()
                if counter % 4 == 0 {self?.checkSound(stamp); self?.checkFrames(stamp)}
                if counter % 20 == 19 {self?.refreshDisplays(stamp)}
                counter+=1
                try? await Task.sleep(nanoseconds:500_000_000)
            }
        }
    }
    private func refreshDisplays(_ stamp:Int) {
        guard !checking else{return}
        checking=true
        Task {
            defer {checking=false}
            guard let latest:DesktopStatus=try? await api.request("api/status"),stamp==epoch else{return}
            if let reason=latest.problem(windows:windows) {return fail(reason)}
            let old=current
            status=latest
            if current?.id != old?.id || current?.portrait != old?.portrait {
                bar.report("Cambió la pantalla remota. Actualizando video…")
                restart()
            } else {populate()}
        }
    }
    private func checkFrames(_ stamp:Int) {
        guard !checkingFrames,let frame=receiver?.latest,now-frame>3,let session else{return}
        struct Stats: Decodable {let framesEncoded:Int64}
        checkingFrames=true
        Task {
            defer {checkingFrames=false}
            guard let stats:Stats=try? await api.request("api/sessions/"+session+"/stats"),
                  stamp==epoch,receiver?.latest==frame else{return}
            health.sampleRemote(stats.framesEncoded,now:now)
        }
    }
    private func checkSound(_ stamp:Int) {
        peer?.statistics { [weak self] report in
            let audio=report.statistics.values.first { sample in
                sample.type=="inbound-rtp" && ((sample.values["kind"] as? String)=="audio" || (sample.values["mediaType"] as? String)=="audio")
            }
            let packets=(audio?.values["packetsReceived"] as? NSNumber)?.int64Value
            let energy=(audio?.values["totalAudioEnergy"] as? NSNumber)?.doubleValue
            Task { @MainActor in
                guard let self,self.epoch==stamp else{return}
                self.bar.audioStatus.stringValue=self.sound.update(packets:packets,energy:energy,muted:self.muted,negotiated:self.negotiated)
            }
        }
    }
    private func check() {
        guard let peer else{return}
        if let latest=receiver?.latest {health.receivedFrame(at:latest)}
        let stable = ![.failed,.closed,.disconnected].contains(peer.iceConnectionState)
        let state=health.state(now:now,connected:stable,input:controls.input?.readyState == .open)
        let permission=status.accessibility != false
        bar.available(state == .ready && permission)
        displays.isEnabled=true;quality.isEnabled=true
        switch state {
        case .retry: recover()
        case .waiting: bar.report("Esperando la primera imagen…")
        case .videoOnly: bar.report("Solo video · esperando el canal de control…")
        case .interrupted: bar.report("Conexión interrumpida · entrada suspendida…")
        case .ready:
            if connectedAt == nil {connectedAt=now}
            if now-(connectedAt ?? now)>30 {retries=0}
            bar.updateFocus()
            bar.report(permission ? "Conectado · \(controls.releaseName) para volver a los controles locales" : "Solo video · falta permiso de Accesibilidad en la Mac remota.")
        }
    }
    private func recover() {
        guard retries<3 else{return fail("Se perdió la conexión. Comprueba la red, Tailscale y el anfitrión.")}
        retries+=1
        begin()
    }
    private func fail(_ message:String) {
        clearPeer()
        retry.isHidden=false
        displays.isEnabled=true;quality.isEnabled=true
        bar.report(message)
        window.makeFirstResponder(retry)
    }
    func windowDidResignKey(_ notification:Notification) {controls.clearKeys();bar.updateFocus()}
    func windowDidBecomeKey(_ notification:Notification) {bar.updateFocus()}
    func windowWillClose(_ notification:Notification) {
        closed=true
        transfers?.cancel()
        clearPeer()
        KiwyHomeController.hideDockWhenIdle()
    }
    func close(){if !closed {window.close()}}
    private func releaseSession(_ id:String) {
        Task { [api] in let _:Empty?=try? await api.request("api/sessions/"+id,delete:true) }
    }
    private func clearPeer() {
        epoch+=1
        monitor?.cancel();monitor=nil
        attempt?.cancel();attempt=nil
        bar.available(false)
        controls.input?.close();controls.input=nil
        peer?.close(); peer=nil; receiver=nil
        view?.delegate=nil;view?.removeFromSuperview();view=nil
        if let session {self.session=nil;releaseSession(session)}
        sound=SoundMeter()
        bar.audioStatus.stringValue=""
    }
}
