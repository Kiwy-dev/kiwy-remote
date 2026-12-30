import AppKit
import Combine

enum DirectRole:String,Identifiable {
    case create,join
    var id:String {rawValue}
}

@MainActor final class DirectSession:ObservableObject {
    enum Phase {case entry,working,exchange,compare,ready}
    enum Screen {case idle,creating,sharing,offered,joining,watching}
    typealias Issue=DirectCode.Issue
    @Published private(set) var recordID:UUID?
    @Published var role:DirectRole
    @Published var internet=true
    @Published var input=""
    @Published private(set) var phase=Phase.entry
    @Published private(set) var code=""
    @Published private(set) var expiry:Date?
    @Published private(set) var check=""
    @Published private(set) var confirmed=false
    @Published var notice=""
    @Published private(set) var screen=Screen.idle
    @Published private(set) var sharedTarget:KiwyShareSource.Target?
    @Published private(set) var switching=false
    @Published private(set) var control=false
    @Published private(set) var requested=false
    @Published private(set) var platform=""
    let media=KiwyPairMedia()
    let files:DirectFiles
    @Published private(set) var quality = PairVideo.automatic
    @Published private(set) var pendingQuality:PairVideo?
    @Published private(set) var qualityError=""
    private var qualityJob:Task<Void,Never>?
    @Published private(set) var fpsLimit=60
    // The rules live in DirectVideoPolicy.swift. Publish only what the interface shows.
    private var video=DirectVideoNegotiation() {
        didSet {
            if quality != video.active {quality=video.active}
            if pendingQuality != video.pending {pendingQuality=video.pending}
            if fpsLimit != video.limit {fpsLimit=video.limit}
        }
    }
    private(set) var queuedVideo:DirectPacket?
    private var rememberVideo:((PairVideo)->Void)?
    var canSetQuality:Bool {verifies && screen == .watching && link?.videoPolicy.canRequest==true}
    private var pendingSDP:String?
    private var link:DirectLink?
    private let supportsStreaming:Bool
    private let supportsParallel:Bool
    // Names the current offer on the wire. Nil when the peer predates independent screens.
    private var screenID:String?
    private var screenAnnounced=false
    // Local generation. Work started for an earlier screen must not touch a newer one.
    private var screenRun=0
    private let manualHistory:DirectHistory?
    private var negotiation:Task<Void,Never>?
    private var mediaTask:Task<Void,Never>?
    private var mediaTimeout:Task<Void,Never>?
    var event:((String)->Void)?
    var verifies:Bool {phase == .ready && link?.verified==true}
    var allowFiles:Bool {verifies && !switching && screen != .creating && screen != .offered && screen != .joining}
    /// Both peers negotiated a screen that can end without closing the session.
    var independentScreen:Bool {verifies && link?.parallel==true}
    /// The only rule about files for starting, accepting or changing a view.
    var screenAvailable:Bool {
        guard verifies else{return false}
        // A file still being prepared would reach the peer after the offer and be refused.
        return !files.busy || (independentScreen && !files.preparing && !files.needsHostDecision)
    }
    var canStopScreen:Bool {independentScreen && screen != .idle}
    var creating:Bool {role == .create}
    init(_ role:DirectRole,supportsStreaming:Bool=true,supportsParallel:Bool=true,manualHistory:DirectHistory?=nil,pinStore:TransferPIN?=nil){
        files=DirectFiles(pinStore:pinStore)
        self.role=role;self.supportsStreaming=supportsStreaming;self.manualHistory=manualHistory
        self.supportsParallel=supportsParallel
        files.isHost={ [weak self] in self?.creating ?? true }
        files.pauseInput={ [weak self] in self?.media.pauseForLocalPanel() ?? {} }
    }
    func begin(){
        guard phase == .entry else{return}
        let value=input
        if !creating {
            do {_=try DirectCode.parse(value)}
            catch {notice=error.localizedDescription;return}
        }
        let link=DirectLink(creator:creating,internet:internet,supportsStreaming:supportsStreaming,supportsParallel:supportsParallel)
        self.link=link
        files.bind(link)
        link.onOpen={ [weak self,weak link] check in
            guard let self,let link,self.link===link else{return}
            self.phase = .compare;self.code="";self.input="";self.check=check
            self.notice=""
            self.event?("open")
        }
        link.onVerified={ [weak self,weak link] in
            guard let self,let link,self.link===link else{return}
            self.recordID=self.manualHistory?.record()
            self.phase = .ready;self.expiry=nil
            self.check="";self.notice=""
            self.event?("verified")
        }
        link.onFailure={ [weak self,weak link] reason in
            if let self,let link,self.link===link {self.stop(reason)}
        }
        link.onPacket={ [weak self,weak link] packet in
            if let self,let link,self.link===link {self.handle(packet)}
        }
        phase = .working;input="";notice="Buscando una ruta directa…"
        negotiation=Task { [weak self] in
            do {
                let output=try await (link.creator ? link.invite():link.join(value))
                guard let self,self.link===link,!link.opened else{return}
                self.phase = .exchange;self.notice="";self.code=output.value
                self.expiry=Date(timeIntervalSince1970:TimeInterval(output.expires))
                self.event?(link.creator ? "invite":"reply")
            } catch {
                if let self,self.link===link {self.stop((error as? Issue)?.errorDescription ?? Issue.noRoute.localizedDescription)}
            }
        }
    }
    func apply(){
        guard creating,phase == .exchange,let link else{return}
        let value=input
        do {
            let offer=try DirectCode.parse(code)
            _=try DirectCode.parse(value,replyingTo:offer)
        } catch {notice=error.localizedDescription;return}
        phase = .working;notice="Conectando con el otro equipo…";input="";code=""
        negotiation=Task { [weak self] in
            do {try await link.apply(value)}
            catch {if let self,self.link===link {self.stop((error as? Issue)?.errorDescription ?? Issue.noRoute.localizedDescription)}}
        }
    }
    func confirm(){
        guard phase == .compare,!confirmed,let link else{return}
        confirmed=true;link.confirm()
    }
    func restoreVideo(from history:DirectHistory,id:UUID) {
        guard !creating,verifies,let row=history.entries.first(where:{$0.id==id}),let binding=row.binding else{return}
        video.active=PairVideo(row.videoProfile) ?? .automatic
        rememberVideo={ [weak history] value in
            guard let history,history.entries.contains(where:{$0.id==id && $0.binding==binding}) else{return}
            history.setVideoProfile(id,value)
        }
    }
    func setResolution(_ lines:Int) {requestQuality(video.resize(lines))}
    func setQuality(_ value:PairVideo) {requestQuality(video.choose(value))}
    private func requestQuality(_ request:DirectVideoNegotiation.Request?) {
        guard canSetQuality,let request,let link,
              link.send(DirectPacket(t:"videoConfig",n:request.n,profile:request.sent.wire)) else{return}
        video.commit(request)
        qualityError=""
        qualityJob?.cancel()
        qualityJob=Task { [weak self] in
            try? await Task.sleep(nanoseconds:8_000_000_000)
            guard !Task.isCancelled, let self, self.video.serial==request.n else{return}
            self.expireQualityRequest()
        }
    }
    func expireQualityRequest() {
        guard video.expire() else{return}
        qualityError="El otro equipo no confirmó la calidad. Vuelve a intentarlo."
        if video.limitsChanged {adaptQuality()}
    }
    private func adaptQuality() {
        guard canSetQuality else{return}
        media.renderLimit=video.renderLimit
        requestQuality(video.adapt())
    }
    func displayLimitChanged(_ limit:Int) {
        guard verifies,let link else{return}
        let policy=link.videoPolicy
        if policy.canApply {
            guard screen == .sharing,!switching,policy.extended,video.hostLimit != limit else{return}
            video.hostLimit=limit
            enforceHostLimit(link)
            link.send(DirectPacket(t:"videoLimits",maxFPS:limit))
        } else if policy.canRequest,screen == .watching,video.viewerLimit != limit {
            video.viewerLimit=limit
            adaptQuality()
        }
    }
    private func configureVideo(_ packet:DirectPacket, link:DirectLink) {
        guard link.videoPolicy.canApply,let n=packet.n,n>0,n<=Int(Int32.max) else{return}
        let sharing=screen == .sharing || screen == .joining
        // ScreenCaptureKit may still be applying an earlier request after the viewer times out,
        // or replacing the captured view. Keep only the latest request and validate it when its
        // turn comes. Never update one stream concurrently.
        if sharing,switching || qualityJob != nil {
            queuedVideo=DirectPacket(t:"videoConfig",n:n,profile:packet.profile)
            return
        }
        guard sharing,let value=PairVideo(packet.profile),
              value.rate <= link.videoPolicy.ceiling(media.displayLimit) else {
            link.send(DirectPacket(t:"videoResult",n:n,profile:quality.wire,applied:false));return
        }
        applyHostVideo(value,link:link,request:n)
    }
    private func applyQueuedVideo(_ link:DirectLink) {
        guard !switching,qualityJob==nil,let next=queuedVideo else{return}
        queuedVideo=nil
        configureVideo(next,link:link)
    }
    // Poll instead of awaiting the job: a capture that never answers must not outlive
    // cancellation, and stop() has to work at any time.
    private func waitForVideo(_ link:DirectLink) async throws {
        let deadline=ContinuousClock.now.advanced(by:.seconds(10))
        while self.link===link,qualityJob != nil {
            guard ContinuousClock.now<deadline else{
                throw AlertMessage((link.parallel ? "Se dejó de compartir":"Se cerró la sesión")+" porque la captura no respondió al cambiar la vista.")
            }
            try await Task.sleep(nanoseconds:20_000_000)
        }
        try Task.checkCancellation()
    }
    private func enforceHostLimit(_ link:DirectLink) {
        guard link.videoPolicy.canApply,link.videoPolicy.extended,screen == .sharing,!switching,
              qualityJob==nil,quality.rate>video.hostLimit else{return}
        applyHostVideo(quality.limited(to:video.hostLimit),link:link,request:nil)
    }
    private func applyHostVideo(_ value:PairVideo,link:DirectLink,request:Int?) {
        qualityJob=Task { [weak self] in
            guard let self,self.link===link else{return}
            let applied:Bool
            do {try await self.media.applyVideo(value);applied=true} catch {applied=false}
            guard self.link===link,!Task.isCancelled else{return}
            self.qualityJob=nil
            if applied {self.video.active=value}
            if let request,!link.send(DirectPacket(t:"videoResult",n:request,profile:self.quality.wire,applied:applied)) {return}
            self.applyQueuedVideo(link)
            if request != nil || applied {self.enforceHostLimit(link)}
        }
    }
    private func handle(_ packet:DirectPacket){
        guard verifies,let link else{return}
        switch packet.t {
        case "videoConfig":configureVideo(packet,link:link)
        case "videoLimits":
            // A display may change while the user is still reading the offer.
            guard link.videoPolicy.canRequest,link.videoPolicy.extended,screen != .idle else{return}
            let limit=PairVideo.peerLimit(packet.maxFPS,extended:true)
            if video.hostLimit != limit {video.hostLimit=limit;adaptQuality()}
        case "videoResult":
            // A timeout unlocks the controls. Only the latest request may still be acknowledged.
            guard canSetQuality else{return}
            switch video.resolve(n:packet.n,profile:packet.profile,applied:packet.applied) {
            case .ignored:return
            case .refused:qualityError="El equipo no pudo aplicar la calidad. Vuelve a intentarlo."
            case .applied(let preference):
                qualityError=""
                if let preference {rememberVideo?(preference)}
            }
            qualityJob?.cancel();qualityJob=nil
            media.renderLimit=video.renderLimit
            if video.limitsChanged {adaptQuality()}
        case "offer":
            guard !creating,screen == .idle,let sdp=packet.sdp,let requested=packet.control,
                  (try? KiwyPairMedia.validate(sdp,allowControl:requested)) != nil,
                  !sdp.lowercased().contains(" typ relay"),
                  !link.parallel || DirectFile.validID(packet.id ?? "") else{return stop(Issue.channel.localizedDescription)}
            screenRun+=1
            screenID=link.parallel ? packet.id:nil
            screenAnnounced=true
            if link.parallel {notice=""}
            self.requested=requested
            platform=["macos","android","windows"].contains(packet.platform ?? "") ? (packet.platform ?? ""):""
            video.hostLimit=PairVideo.peerLimit(packet.maxFPS,extended:link.videoPolicy.extended)
            pendingSDP=sdp;screen = .offered;timeout()
            event?("offered")
        case "answer":
            if link.parallel {
                guard creating,let id=packet.id,DirectFile.validID(id) else{return stop(Issue.channel.localizedDescription)}
                // A reply that crossed with the end of its own offer.
                guard id==screenID else{return}
            }
            guard creating,screen == .creating,let sdp=packet.sdp,!sdp.lowercased().contains(" typ relay")
            else{return stop(Issue.channel.localizedDescription)}
            screen = .joining
            let run=screenRun
            mediaTask=Task { [weak self] in
                guard let self,self.current(link,run) else{return}
                do {
                    try await self.media.finish(sdp:sdp)
                    guard self.current(link,run) else{return}
                    self.screen = .sharing;self.mediaTimeout?.cancel();self.event?("sharing")
                    self.displayLimitChanged(self.media.displayLimit)
                } catch {if self.current(link,run) {self.endScreen("No se pudo conectar la pantalla.")}}
            }
        case "screenEnd":
            guard link.parallel,let id=packet.id,DirectFile.validID(id) else{return stop(Issue.channel.localizedDescription)}
            guard id==screenID else{return}
            let reason:String
            if creating {reason=screen == .creating ? "El otro equipo no aceptó la pantalla.":"El otro equipo dejó de ver la pantalla."}
            else {reason=screen == .offered ? "El otro equipo retiró la pantalla.":"El otro equipo dejó de compartir su pantalla."}
            // Never echo it back.
            clearScreen(reason)
            event?("screenEnded")
        case "file","fileBatch","batchAccept","pinRequired","pinReply","accept","chunk","ack","digest","saved","cancel":
            files.receive(packet,allowRequest:allowFiles)
        default:stop(Issue.channel.localizedDescription)
        }
    }
    private func current(_ link:DirectLink,_ run:Int)->Bool {self.link===link && screenRun==run}
    /// Release only the capture, video and control. Files, trust and the link stay.
    private func clearScreen(_ message:String){
        let hadControl=control || media.controlPaused
        screenRun+=1;screenID=nil;screenAnnounced=false
        mediaTimeout?.cancel();mediaTimeout=nil
        mediaTask?.cancel();mediaTask=nil
        qualityJob?.cancel();qualityJob=nil
        queuedVideo=nil;qualityError=""
        media.displayChanged=nil;media.controlChanged=nil;media.ended=nil;media.stop()
        video.endScreen(started:creating || screen == .watching)
        screen = .idle;sharedTarget=nil;switching=false;pendingSDP=nil
        requested=false;control=false;platform=""
        notice=message
        // Anything outside this session that shows active control must clear it.
        if hadControl {event?("revoked")}
    }
    // Without the negotiated capability the peer only understands a closed session.
    private func endScreen(_ message:String){
        guard let link,link.parallel,let id=screenID else{return stop(message)}
        let announced=screenAnnounced
        clearScreen(message)
        if announced,!link.send(DirectPacket(t:"screenEnd",id:id)) {return}
        event?("screenEnded")
    }
    /// Reject, cancel or stop the screen from this side, keeping any transfer.
    func stopScreen(){
        guard canStopScreen else{return}
        endScreen("")
    }
    private func observe(_ link:DirectLink,_ run:Int){
        media.displayChanged={ [weak self] limit in self?.displayLimitChanged(limit) }
        media.ended={ [weak self,weak link] reason in
            if let self,let link,self.current(link,run) {self.endScreen(reason)}
        }
        media.controlChanged={ [weak self,weak link] granted in
            guard let self,let link,self.current(link,run) else{return}
            self.control=granted
            if self.media.controlPaused {self.event?("paused");return}
            if !granted {self.requested=false}
            self.event?(granted ? "granted":"revoked")
        }
    }
    private func timeout(){
        mediaTimeout?.cancel()
        let run=screenRun
        mediaTimeout=Task { [weak self] in
            try? await Task.sleep(nanoseconds:90_000_000_000)
            guard !Task.isCancelled,let self,self.screenRun==run else{return}
            self.endScreen("El otro equipo no completó la conexión de pantalla.")
        }
    }
    func share(control:Bool,target:KiwyShareSource.Target?=nil,autoView:Bool=false){
        guard creating,screenAvailable,let link,screen == .idle else{return}
        screenRun+=1
        let run=screenRun
        let id=link.parallel ? UUID().uuidString.lowercased().replacingOccurrences(of:"-",with:""):nil
        screenID=id;screenAnnounced=false
        observe(link,run)
        requested=control;screen = .creating;notice=""
        mediaTask=Task { [weak self] in
            guard let self,self.current(link,run) else{return}
            do {
                let sdp=try await self.media.offer(ice:link.ice,control:self.requested,target:target)
                guard self.current(link,run),link.verified else{return}
                guard !self.files.needsHostDecision else{throw CancellationError()}
                let hasInput=sdp.contains("m=application ")
                guard !hasInput || self.requested else{
                    self.clearScreen("Vuelve a elegir Solo imagen.");return
                }
                self.sharedTarget=self.media.sharedTarget
                self.timeout()
                self.video.hostLimit=self.media.displayLimit
                self.screenAnnounced=true
                link.send(DirectPacket(t:"offer",id:id,sdp:sdp,control:hasInput,platform:"macos",
                                       autoView:autoView && hasInput ? true:nil,
                                       maxFPS:link.videoPolicy.extended ? self.video.hostLimit:nil))
            } catch {
                guard self.current(link,run) else{return}
                self.clearScreen((error as? AlertMessage)?.errorDescription ?? "No se compartió la pantalla.")
            }
        }
    }
    func switchTarget(_ target:KiwyShareSource.Target){
        guard creating,screenAvailable,let link,screen == .sharing,!switching,
              let previous=sharedTarget,previous != target else{return}
        switching=true;notice=""
        let run=screenRun
        let hadControl=requested
        let resume=media.pauseForLocalPanel()
        mediaTask=Task { [weak self] in
            guard let self,self.current(link,run) else{return}
            do {
                try await self.waitForVideo(link)
                guard self.current(link,run) else{return}
                // The media layer revalidates the control grant and the source revalidates the target.
                guard self.creating,self.verifies,self.screen == .sharing,
                      self.sharedTarget==previous else{throw CancellationError()}
                try await self.media.switchTarget(target)
                guard self.current(link,run) else{return}
                guard link.verified,self.media.sharedTarget==target else{throw CancellationError()}
                self.sharedTarget=target
                resume()
                self.switching=false
                if hadControl && !self.requested {
                    self.notice="Se retiró el control. La nueva vista es de solo imagen."
                }
                self.displayLimitChanged(self.media.displayLimit)
                guard self.current(link,run) else{return}
                self.applyQueuedVideo(link)
                self.enforceHostLimit(link)
            } catch {
                guard self.current(link,run) else{return}
                self.endScreen((error as? AlertMessage)?.errorDescription ??
                    (link.parallel ? "Se dejó de compartir":"Se cerró la sesión")+" porque no se pudo cambiar la vista.")
            }
        }
    }
    func viewScreen(){
        guard !creating,screenAvailable,let link,screen == .offered,let sdp=pendingSDP else{return}
        let run=screenRun,id=screenID
        observe(link,run)
        pendingSDP=nil;screen = .joining
        mediaTask=Task { [weak self] in
            guard let self,self.current(link,run) else{return}
            do {
                let reply=try await self.media.answer(sdp:sdp,ice:link.ice,touchOnly:self.platform=="android")
                guard self.current(link,run),link.send(DirectPacket(t:"answer",id:id,sdp:reply)) else{return}
                self.screen = .watching;self.mediaTimeout?.cancel();self.event?("watching")
                self.video.beginWatching(viewerLimit:self.media.displayLimit)
                self.adaptQuality()
            } catch {if self.current(link,run) {self.endScreen("No se pudo presentar la pantalla.")}}
        }
    }
    func revoke(){
        guard verifies else{return}
        requested=false;control=false;media.revokeControl()
    }
    func stop(_ reason:String=""){
        let old=link;link=nil;recordID=nil
        screenRun+=1;screenID=nil;screenAnnounced=false
        qualityJob?.cancel();qualityJob=nil;video=DirectVideoNegotiation()
        qualityError="";rememberVideo=nil;queuedVideo=nil
        negotiation?.cancel();negotiation=nil
        mediaTimeout?.cancel();mediaTimeout=nil
        mediaTask?.cancel();mediaTask=nil
        media.displayChanged=nil;media.controlChanged=nil;media.ended=nil;media.stop()
        files.stop();old?.close()
        phase = .entry;notice=reason;screen = .idle
        sharedTarget=nil;switching=false
        input="";code="";check="";expiry=nil;confirmed=false
        requested=false;control=false;platform="";pendingSDP=nil
        if old != nil {event?(reason.isEmpty ? "closed":"error")}
    }
}
