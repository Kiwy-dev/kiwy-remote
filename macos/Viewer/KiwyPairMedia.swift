import AppKit
import Network
import WebRTC

/// Bounds for the transmitted image. Never change the physical display or select a source.
struct PairVideo: Equatable, Sendable {
    static let resolutions = [0, 480, 720, 1080]
    static let rates = [0, 15, 24, 30, 60, 90, 120]
    static let automatic = PairVideo(lines: 0, rate: 0)
    let lines: Int
    let rate: Int
    private init(lines: Int, rate: Int) { self.lines = lines; self.rate = rate }
    var wire: String { "\(lines)@\(rate)" }
    init?(_ raw: String?) {
        guard let raw, raw.utf8.count <= 8 else { return nil }
        let parts = raw.split(separator:"@", omittingEmptySubsequences:false)
        guard parts.count == 2, let lines = Int(parts[0]), let rate = Int(parts[1]),
              Self.resolutions.contains(lines), Self.rates.contains(rate),
              raw == "\(lines)@\(rate)" else { return nil }
        self.init(lines:lines,rate:rate)
    }
    // Allow fractional display timings such as 59.94 and 119.88 Hz.
    static func displayLimit(_ hz:Double) -> Int {
        guard hz.isFinite,hz>0 else{return 60}
        return rates.last { $0>0 && Double($0)<=hz+0.2 } ?? 15
    }
    static func peerLimit(_ advertised:Int?, extended:Bool) -> Int {
        guard extended,let advertised,(15...120).contains(advertised) else{return 60}
        return displayLimit(Double(advertised))
    }
    func limited(to ceiling:Int) -> PairVideo {
        PairVideo(lines:lines,rate:Self.rates.last { $0<=min(rate,ceiling) } ?? 0)
    }
    @MainActor static func screenLimit(_ screen:NSScreen?) -> Int {
        guard let screen else{return 60}
        let key=NSDeviceDescriptionKey("NSScreenNumber")
        let id=(screen.deviceDescription[key] as? NSNumber)?.uint32Value
        let hz=id.flatMap { CGDisplayCopyDisplayMode($0)?.refreshRate } ?? 0
        let maximum=Double(screen.maximumFramesPerSecond)
        return displayLimit(hz>0 ? (maximum>0 ? min(hz,maximum) : hz) : maximum)
    }
    var macFPS: Int32 { Int32(rate == 0 ? 24 : rate) }
    func fit(_ width:Int, _ height:Int) -> (width:Int,height:Int) {
        let longSide = lines == 480 ? 854 : lines == 720 ? 1280 : 1920
        let shortSide = lines == 0 ? 1080 : lines
        let scale=min(1.0,Double(longSide)/Double(max(width,height)),Double(shortSide)/Double(min(width,height)))
        return (max(2,Int(Double(width)*scale)/2*2), max(2,Int(Double(height)*scale)/2*2))
    }

    // Only numerical inbound counters. Never include candidate addresses or track IDs.
    static func summary(fps: NSNumber?, rtt: NSNumber?, jitter: NSNumber?, dropped: NSNumber?) -> String? {
        var lines = [String]()
        func add(_ value: NSNumber?, _ label: String, _ unit: String, scale: Double = 1) {
            guard let n = value?.doubleValue, (n * scale).isFinite, n >= 0 else { return }
            lines.append(label + String(format: "%.0f", n * scale) + unit)
        }
        add(fps, "", " fps")
        add(rtt, "Ida y vuelta ", " ms", scale: 1000)
        add(jitter, "Variación ", " ms", scale: 1000)
        add(dropped, "Descartados ", "")
        return lines.isEmpty ? nil : lines.joined(separator: " · ")
    }
}

struct KiwyICE: Codable {
    let url: String
    let username, credential: String?

    // Keep per-session TURN credentials only in memory, separate from the URI.
    func validated() throws -> RTCIceServer {
        let error=AlertMessage("El servicio devolvió un servidor de conexión no válido.")
        guard url.utf8.count<=512,let colon=url.firstIndex(of:":") else{throw error}
        let scheme=String(url[..<colon])
        let address=String(url[url.index(after:colon)...])
        guard ["stun","turn","turns"].contains(scheme),
              address.range(of:#"^[a-zA-Z0-9.\[\]:-]+(?:\?transport=(tcp|udp))?\z"#,options:.regularExpression) != nil,
              let parts=URLComponents(string:"https://"+address),
              let host=parts.host,!host.isEmpty,host.count<=253,
              !address.split(separator:"?")[0].hasSuffix(":"),
              (1...65535).contains(parts.port ?? 3478) else{throw error}
        if host.hasPrefix("[") && host.hasSuffix("]") {
            guard IPv6Address(String(host.dropFirst().dropLast())) != nil else{throw error}
        } else if host.allSatisfy({$0.isNumber || $0=="."}) {
            guard IPv4Address(host) != nil else{throw error}
        } else {
            guard host.split(separator:".",omittingEmptySubsequences:false).allSatisfy({
                !$0.isEmpty && $0.count<=63 && !$0.hasPrefix("-") && !$0.hasSuffix("-")
            }) else{throw error}
        }
        if scheme=="stun" {
            guard parts.query==nil,(username ?? "").isEmpty,(credential ?? "").isEmpty else{throw error}
            return RTCIceServer(urlStrings:[url])
        }
        guard let username,let credential,
              [username,credential].allSatisfy({ (1...1024).contains($0.utf8.count) && $0.rangeOfCharacter(from:.whitespacesAndNewlines.union(.controlCharacters))==nil })
        else{throw error}
        return RTCIceServer(urlStrings:[url],username:username,credential:credential)
    }
    // One-shot (non-trickle) SDP. A stale interface can keep gathering alive
    // long after another interface has found a working STUN candidate.
    static func usableSnapshot(_ sdp:String,elapsed:Duration)->Bool {
        guard elapsed >= .milliseconds(500) else{return false}
        var host=false, mapped=false
        for line in sdp.split(whereSeparator:\.isNewline) where line.hasPrefix("a=candidate:") {
            let fields=line.lowercased().split(whereSeparator:\.isWhitespace)
            guard fields.count>=8,fields[6]=="typ",fields[7] != "relay" else{return false}
            guard fields[1]=="1",fields[2]=="udp",let port=UInt16(fields[5]),port>0,
                  fields[4] != "0.0.0.0",fields[4] != "::" else{continue}
            if fields[7]=="srflx" {mapped=true}
            if fields[7]=="host" {host=true}
        }
        return mapped || (host && elapsed >= .seconds(5))
    }

    @MainActor static func gather(_ peer:RTCPeerConnection,allowSnapshot:Bool,
                                  check:()throws->Void) async throws -> String? {
        let clock=ContinuousClock()
        let start=clock.now
        while true {
            try Task.checkCancellation()
            try check()
            let elapsed=start.duration(to:clock.now)
            let complete=peer.iceGatheringState == .complete
            if complete || (allowSnapshot && elapsed >= .milliseconds(500)) {
                if let sdp=peer.localDescription?.sdp,sdp.contains("a=candidate:"),
                   complete || usableSnapshot(sdp,elapsed:elapsed) {return sdp}
            }
            if elapsed >= .seconds(20) {return nil}
            try await Task.sleep(nanoseconds:100_000_000)
        }
    }

}

private final class PairObserver:NSObject,RTCPeerConnectionDelegate {
    let failed:(String)->Void
    let track:(RTCVideoTrack)->Void
    var channel:((RTCDataChannel)->Void)?
    var interrupted:(()->Void)?
    init(failed:@escaping(String)->Void,track:@escaping(RTCVideoTrack)->Void) {
        self.failed=failed
        self.track=track
    }
    func peerConnection(_ peer:RTCPeerConnection,didChange state:RTCSignalingState){}
    func peerConnection(_ peer:RTCPeerConnection,didChange state:RTCIceGatheringState){}
    func peerConnection(_ peer:RTCPeerConnection,didChange state:RTCIceConnectionState) {
        if state == .disconnected {interrupted?()}
        if state == .failed || state == .closed {failed("La conexión de asistencia terminó.")}
    }
    func peerConnection(_ peer:RTCPeerConnection,didAdd receiver:RTCRtpReceiver,streams:[RTCMediaStream]) {
        if let video=receiver.track as? RTCVideoTrack {track(video)}
        else {receiver.track?.isEnabled=false}
    }
    func peerConnection(_ peer:RTCPeerConnection,didAdd stream:RTCMediaStream){}
    func peerConnection(_ peer:RTCPeerConnection,didRemove stream:RTCMediaStream){}
    func peerConnectionShouldNegotiate(_ peer:RTCPeerConnection){}
    func peerConnection(_ peer:RTCPeerConnection,didGenerate candidate:RTCIceCandidate){}
    func peerConnection(_ peer:RTCPeerConnection,didRemove candidates:[RTCIceCandidate]){}
    func peerConnection(_ peer:RTCPeerConnection,didOpen channel:RTCDataChannel) {
        if let accept=self.channel {accept(channel)} else {channel.close()}
    }
}

@MainActor
final class KiwyPairMedia {
    static let factory:RTCPeerConnectionFactory = {
        RTCInitializeSSL()
        return RTCPeerConnectionFactory(encoderFactory:RTCDefaultVideoEncoderFactory(),decoderFactory:RTCDefaultVideoDecoderFactory())
    }()
    private let source=KiwyShareSource()
    private var observer:PairObserver?
    private var peer:RTCPeerConnection?
    private var surface:PairRemoteSurface?
    var displayLimit:Int {
        sending ? source.displayLimit : PairVideo.screenLimit(view.window?.screen ?? NSScreen.main)
    }
    var displayChanged:((Int)->Void)?
    var renderLimit=60 {
        didSet {surface?.tuneRendering(renderLimit)}
    }
    private var pendingControl=false
    // An SDP answer must mirror the original offer even after local withdrawal.
    // Negotiating SCTP never grants permission on its own.
    private var advertisedControl=false
    private var authorized=false
    private var controlDisplay:CGDirectDisplayID?
    private var changingSource=false
    private var panelPauses=Set<UUID>()
    private var inputGeneration=0
    private(set) var controlPaused=false
    var sharedTarget:KiwyShareSource.Target? {sending ? source.target:nil}
    private var channel:RTCDataChannel?
    private var delegate:PairDataDelegate?
    private var hostInput:KiwyPairInput?
    private var safety:PairControlSafety?
    private var envelope=InputEnvelope()
    private var controlTimeout:Task<Void,Never>?
    var controlChanged:((Bool)->Void)?
    private let inputLabel="kiwy-input-v1"
    private var watchdog:Task<Void,Never>?
    private var ticket=0
    private var sending=false
    private let constraints=RTCMediaConstraints(mandatoryConstraints:nil,optionalConstraints:nil)
    let view=NSView(frame:NSRect(x:0,y:0,width:800,height:450))
    var ended: ((String)->Void)?

    init() {
        view.setAccessibilityElement(true)
        view.setAccessibilityRole(.group)
        view.setAccessibilityLabel("Pantalla compartida · solo video, sin audio ni control")
    }
    private func prepare(_ ice:[KiwyICE],sending:Bool,touchOnly:Bool=false) throws -> RTCPeerConnection {
        stop()
        self.sending=sending
        let stamp=ticket
        guard ice.count<=24 else{throw AlertMessage("Demasiados servidores de conexión.")}
        let config=RTCConfiguration()
        config.sdpSemantics = .unifiedPlan
        config.iceServers=try ice.map{try $0.validated()}
        let delegate=PairObserver(failed:{[weak self] reason in
            Task { @MainActor in self?.end(stamp,reason) }
        },track:{[weak self] track in
            Task { @MainActor in
                guard let self,self.ticket==stamp,!sending else{return}
                self.show(track,touchOnly:touchOnly)
            }
        })
        delegate.channel={ [weak self] channel in
            DispatchQueue.main.async {
                guard let self,self.ticket==stamp,!self.sending,self.pendingControl,self.channel==nil else {
                    channel.close();return
                }
                self.attach(channel)
            }
        }
        delegate.interrupted={ [weak self] in
            DispatchQueue.main.async {
                if self?.ticket==stamp {self?.revokeControl()}
            }
        }
        guard let peer=Self.factory.peerConnection(with:config,constraints:constraints,delegate:delegate) else {
            throw AlertMessage("WebRTC no se pudo iniciar.")
        }
        self.peer=peer
        observer=delegate
        return peer
    }
    private func show(_ track:RTCVideoTrack,touchOnly:Bool) {
        surface?.close()
        let desktop=PairRemoteSurface(track,frame:view.bounds,touchOnly:touchOnly)
        view.addSubview(desktop)
        surface=desktop
        desktop.tuneRendering(renderLimit)
        if authorized {desktop.setChannel(channel)}
    }
    private func attach(_ channel:RTCDataChannel) {
        guard channel.label==inputLabel,channel.isOrdered,channel.maxRetransmits==UInt16.max,
              channel.maxPacketLifeTime==UInt16.max else {channel.close();return}
        self.channel=channel
        let generation=inputGeneration
        let receiver=PairDataDelegate { [weak self] channel,message in
            guard let self,self.channel===channel,self.pendingControl else{return}
            switch channel.readyState {
            case .closed,.closing: self.revokeControl()
            case .open:
                guard generation==self.inputGeneration,!self.controlPaused else{return}
                if let message {self.handle(message)}
                else if self.sending {self.beginInput()}
            default:break
            }
        }
        delegate=receiver
        channel.delegate=receiver
        if sending && channel.readyState == .open {beginInput()}
    }
    private func beginInput() {
        guard !authorized,!controlPaused,controlTimeout==nil else{return}
        let stamp=ticket
        controlTimeout=Task { [weak self] in
            for _ in 0..<40 {
                guard let self,!Task.isCancelled,stamp==self.ticket,self.pendingControl else{return}
                if self.source.deliveringFrames {
                    self.activateInput()
                    // Some receivers install their delegate one main-queue turn
                    // after onDataChannel. Repeat the grant, never input events.
                    for pause:UInt64 in [250_000_000, 850_000_000] {
                        try? await Task.sleep(nanoseconds:pause)
                        guard !Task.isCancelled,stamp==self.ticket,self.authorized,
                              let channel=self.channel,channel.readyState == .open else{return}
                        guard self.safety?.available==true,self.source.deliveringFrames else{return self.revokeControl()}
                        channel.sendData(RTCDataBuffer(data:Data(#"{"type":"control","enabled":true}"#.utf8),isBinary:false))
                    }
                    return
                }
                try? await Task.sleep(nanoseconds:100_000_000)
            }
            if let self,!Task.isCancelled,stamp==self.ticket {self.revokeControl()}
        }
    }
    private func activateInput() {
        guard !controlPaused,let display=source.selectedDisplay,display==controlDisplay,let make=KiwyPairInput.make,
              let channel,channel.readyState == .open else{return revokeControl()}
        let stamp=ticket
        let gate=PairControlSafety(display:display) { [weak self] in
            if self?.ticket==stamp {self?.revokeControl()}
        }
        safety=gate
        guard gate.arm() else{return revokeControl()}
        hostInput=make(display)
        let grant=RTCDataBuffer(data:Data(#"{"type":"control","enabled":true}"#.utf8),isBinary:false)
        guard channel.sendData(grant) else{return revokeControl()}
        authorized=true
        controlChanged?(true)
    }
    private func handle(_ message:RTCDataBuffer) {
        if !sending {
            struct Grant:Decodable {let type:String,enabled:Bool}
            guard !message.isBinary,
                  let permit=try? JSONDecoder().decode(Grant.self,from:message.data),
                  permit.type=="control" else{return}
            guard permit.enabled else{return revokeControl()}
            guard !authorized else{return}
            authorized=true
            view.setAccessibilityLabel("Pantalla de asistencia con control")
            surface?.setChannel(channel)
            controlChanged?(true)
            return
        }
        guard authorized,!controlPaused,let hostInput,let safety else{return}
        guard safety.available,source.selectedDisplay==controlDisplay,source.deliveringFrames else{return revokeControl()}
        guard let action=envelope.decode(message.data,binary:message.isBinary) else{return}
        switch action {
        case .release: hostInput.release()
        case .pointer(let data): hostInput.receive(data)
        case .keys(let data):
            guard safety.keyboardOnDisplay() else{hostInput.release();return}
            hostInput.receive(data)
        }
    }
    func viewedThumbnail(_ completion:@escaping @MainActor(Data?)->Void){
        guard !sending,let surface,peer != nil else{completion(nil);return}
        let stamp=ticket
        surface.thumbnail { [weak self] bytes in
            if self?.ticket==stamp {completion(bytes)}
        }
    }
    // Each local interaction owns its own pause. A late or repeated dismissal
    // cannot clear another panel's pause or restore a withdrawn grant.
    func pauseForLocalPanel() -> @MainActor () -> Void {
        guard sending,pendingControl else{return {}}
        let id=UUID()
        panelPauses.insert(id)
        pauseInput()
        return { [weak self] in
            guard let self,self.panelPauses.remove(id) != nil else{return}
            self.resumeIfSafe()
        }
    }
    private func pauseInput(){
        guard pendingControl,!controlPaused else{return}
        controlPaused=true
        controlTimeout?.cancel();controlTimeout=nil
        hostInput?.release()
        envelope=InputEnvelope()
        if authorized {controlChanged?(false)}
    }
    private func resumeIfSafe(){
        guard pendingControl,controlPaused,!changingSource,panelPauses.isEmpty else{return}
        if case .window=source.target {return}
        guard let display=controlDisplay,source.selectedDisplay==display,let channel,
              channel.readyState == .open,source.deliveringFrames,
              !authorized || safety?.canResume==true else{return revokeControl()}
        // The old delegate's queued events still carry the previous generation.
        // Keep the same channel and the same safety interlock throughout.
        inputGeneration+=1
        controlPaused=false
        attach(channel)
        if authorized {controlChanged?(true)}
    }
    func applyVideo(_ profile:PairVideo) async throws {
        guard sending,peer != nil,!changingSource,source.target != nil else {throw CancellationError()}
        try await source.applyVideo(profile)
    }
    func switchTarget(_ target:KiwyShareSource.Target) async throws {
        guard sending,peer != nil,watchdog != nil,!changingSource,let current=source.target else{throw CancellationError()}
        guard current != target else{return}
        let stamp=ticket
        changingSource=true
        pauseInput()
        if case let .display(id)=target,controlDisplay != id {revokeControl()}
        do {
            try check(stamp)
            try await source.switchTarget(target)
            try check(stamp)
            for _ in 0..<40 {
                if source.deliveringFrames {break}
                try await Task.sleep(nanoseconds:100_000_000)
                try check(stamp)
            }
            guard source.target==target,source.deliveringFrames else{
                throw AlertMessage("La nueva vista no envió imagen. Se detuvo la captura.")
            }
            changingSource=false
            resumeIfSafe()
        } catch {
            if stamp==ticket {stop()}
            throw error
        }
    }
    func revokeControl() {
        let notify=pendingControl || authorized
        let wasPaused=controlPaused
        pendingControl=false;authorized=false;controlPaused=false
        controlDisplay=nil;panelPauses.removeAll()
        controlTimeout?.cancel();controlTimeout=nil
        if !wasPaused {hostInput?.release()}
        hostInput=nil
        safety?.stop();safety=nil
        envelope=InputEnvelope()
        surface?.setChannel(nil)
        if let channel {
            channel.delegate=nil
            if sending && channel.readyState == .open {
                channel.sendData(RTCDataBuffer(data:Data(#"{"type":"control","enabled":false}"#.utf8),isBinary:false))
            }
            channel.close()
        }
        channel=nil;delegate=nil
        view.setAccessibilityLabel("Pantalla compartida · solo video, sin audio ni control")
        if notify {controlChanged?(false)}
    }
    private func check(_ stamp:Int) throws {
        try Task.checkCancellation()
        if ticket != stamp {throw CancellationError()}
    }
    private func localDescription(_ peer:RTCPeerConnection,_ description:RTCSessionDescription,_ stamp:Int) async throws -> String {
        try check(stamp)
        try await peer.setLocalDescription(description)
        // Keep the full ICE budget for assisted calls that may need TURN.
        let direct=peer.configuration.iceServers.allSatisfy { server in
            server.urlStrings.allSatisfy { $0.hasPrefix("stun:") }
        }
        guard let sdp=try await KiwyICE.gather(peer,allowSnapshot:direct,check:{try self.check(stamp)}) else {
            throw AlertMessage("No se encontró una ruta para el video. Verifica la red y reintenta.")
        }
        return sdp
    }
    static func validate(_ sdp:String,allowControl:Bool=false) throws {
        guard sdp.utf8.count<=256*1024,!sdp.utf8.contains(0) else {throw AlertMessage("Descripción de pantalla no válida.")}
        let media=sdp.split(whereSeparator: { $0.isNewline }).filter{$0.hasPrefix("m=")}
        let video=media.filter{$0.hasPrefix("m=video ") && !$0.hasPrefix("m=video 0 ")}
        let data=media.filter{line in
            let parts=line.split(separator:" ")
            return parts.count==4 && parts[0]=="m=application" && parts[2]=="UDP/DTLS/SCTP" && parts[3]=="webrtc-datachannel"
        }
        guard video.count==1,data.count<=(allowControl ? 1:0),media.count==1+data.count else{
            throw AlertMessage("La oferta contiene canales incompatibles con esta asistencia.")
        }
    }
    func offer(ice:[KiwyICE],control:Bool=false,target:KiwyShareSource.Target?=nil) async throws -> String {
        let peer=try prepare(ice,sending:true)
        let stamp=ticket
        pendingControl=control
        do {
            let track=try await source.start(factory:Self.factory,control:control,target:target) { [weak self] in
                self?.end(stamp,"Se detuvo la captura de pantalla.")
            }
            try check(stamp)
            let options=RTCRtpTransceiverInit()
            options.direction = .sendOnly
            options.streamIds=["screen"]
            guard peer.addTransceiver(with:track,init:options) != nil else {throw AlertMessage("No se pudo preparar el video.")}
            if pendingControl {
                guard KiwyPairInput.make != nil,let display=source.selectedDisplay else {
                    throw AlertMessage("No se puede habilitar el control de esta pantalla.")
                }
                controlDisplay=display
                let settings=RTCDataChannelConfiguration()
                settings.isOrdered=true
                guard let input=peer.dataChannel(forLabel:inputLabel,configuration:settings) else{
                    throw AlertMessage("El canal de control no está disponible.")
                }
                attach(input)
            }
            let offer=try await peer.offer(for:constraints)
            let sdp=try await localDescription(peer,offer,stamp)
            try check(stamp)
            advertisedControl=sdp.split(whereSeparator: { $0.isNewline }).contains{$0.hasPrefix("m=application ")}
            return sdp
        } catch {
            if ticket==stamp {stop()}
            throw error
        }
    }
    func answer(sdp:String,ice:[KiwyICE],touchOnly:Bool=false) async throws -> String {
        try Self.validate(sdp,allowControl:true)
        let peer=try prepare(ice,sending:false,touchOnly:touchOnly)
        pendingControl=sdp.split(whereSeparator: { $0.isNewline }).contains{$0.hasPrefix("m=application ")}
        let stamp=ticket
        do {
            try check(stamp)
            let options=RTCRtpTransceiverInit();options.direction = .recvOnly
            guard peer.addTransceiver(of:.video,init:options) != nil else {throw AlertMessage("No se pudo preparar el visor.")}
            try await peer.setRemoteDescription(RTCSessionDescription(type:.offer,sdp:sdp))
            try check(stamp)
            let answer=try await peer.answer(for:constraints)
            let result=try await localDescription(peer,answer,stamp)
            watch(stamp)
            return result
        } catch {
            if ticket==stamp {stop()}
            throw error
        }
    }
    func finish(sdp:String) async throws {
        guard let peer,sending else{throw CancellationError()}
        let stamp=ticket
        do {
            try check(stamp)
            try Self.validate(sdp,allowControl:advertisedControl)
            try await peer.setRemoteDescription(RTCSessionDescription(type:.answer,sdp:sdp))
            try check(stamp)
            watch(stamp)
        } catch {
            if ticket==stamp {stop()}
            throw error
        }
    }
    // Read the video peer, not the signaling socket. Keep addresses and IDs out of the UI.
    func viewerMetrics() async -> String? {
        guard !sending,let peer else{return nil}
        let stamp=ticket
        let report:RTCStatisticsReport=await withCheckedContinuation { continuation in
            peer.statistics { continuation.resume(returning:$0) }
        }
        guard !Task.isCancelled,stamp==ticket else{return nil}
        let stats=report.statistics
        let video=stats.values.first { $0.type=="inbound-rtp" && ($0.values["kind"] as? String)=="video" }
        let transport=stats.values.first { $0.type=="transport" && $0.values["selectedCandidatePairId"] != nil }
        let pair=(transport?.values["selectedCandidatePairId"] as? String).flatMap{stats[$0]}
        return PairVideo.summary(fps:video?.values["framesPerSecond"] as? NSNumber,
                                 rtt:pair?.values["currentRoundTripTime"] as? NSNumber,
                                 jitter:video?.values["jitter"] as? NSNumber,
                                 dropped:video?.values["framesDropped"] as? NSNumber)
    }

    private func watch(_ stamp:Int) {
        watchdog?.cancel()
        watchdog=Task { [weak self] in
            var lastLimit=self?.displayLimit
            var disconnected=0
            var established=false
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds:1_000_000_000)
                guard !Task.isCancelled,let self,self.ticket==stamp,let peer=self.peer else{return}
                if self.sending && self.authorized && !self.changingSource && !self.source.deliveringFrames {self.revokeControl()}
                self.surface?.updatePicture()
                if let changed=self.displayChanged {
                    let limit=self.displayLimit
                    if limit != lastLimit {lastLimit=limit;changed(limit)}
                }
                switch peer.iceConnectionState {
                case .connected,.completed: established=true;disconnected=0
                default: disconnected+=1
                }
                if disconnected >= (established ? 10 : 40) {
                    self.end(stamp,"No fue posible mantener la conexión de asistencia.")
                    return
                }
            }
        }
    }
    private func end(_ stamp:Int,_ reason:String) {
        guard stamp==ticket else{return}
        stop()
        ended?(reason)
    }
    func stop() {
        ticket+=1
        advertisedControl=false;changingSource=false
        watchdog?.cancel();watchdog=nil
        revokeControl()
        source.stop()
        surface?.close();surface=nil
        renderLimit=60
        peer?.close();peer=nil
        observer=nil
    }
    deinit {
        watchdog?.cancel();controlTimeout?.cancel();channel?.close();peer?.close()
        let input=hostInput,safety=safety
        Task { @MainActor in input?.release();safety?.stop() }
    }
}
