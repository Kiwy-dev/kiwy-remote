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
    private var qualitySerial=0
    @Published private(set) var fpsLimit=60
    private var hostLimit=60
    private var viewerLimit=60
    private var preferredQuality=PairVideo.automatic
    private var lastRequest:(sent:PairVideo, preference:PairVideo?)?
    private var limitsChangedDuringRequest=false
    private(set) var queuedVideo:DirectPacket?
    private var rememberVideo:((PairVideo)->Void)?
    var canSetQuality:Bool {verifies && !creating && screen == .watching && link?.videoSettings==true}
    private var pendingSDP:String?
    private var link:DirectLink?
    private let supportsStreaming:Bool
    private let manualHistory:DirectHistory?
    private var negotiation:Task<Void,Never>?
    private var mediaTask:Task<Void,Never>?
    private var mediaTimeout:Task<Void,Never>?
    var event:((String)->Void)?
    var verifies:Bool {phase == .ready && link?.verified==true}
    var allowFiles:Bool {verifies && !switching && screen != .creating && screen != .offered && screen != .joining}
    var creating:Bool {role == .create}
    init(_ role:DirectRole,supportsStreaming:Bool=true,manualHistory:DirectHistory?=nil,pinStore:TransferPIN?=nil){
        files=DirectFiles(pinStore:pinStore)
        self.role=role;self.supportsStreaming=supportsStreaming;self.manualHistory=manualHistory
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
        let link=DirectLink(creator:creating,internet:internet,supportsStreaming:supportsStreaming)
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
        quality=PairVideo(row.videoProfile) ?? .automatic
        rememberVideo={ [weak history] value in
            guard let history,history.entries.contains(where:{$0.id==id && $0.binding==binding}) else{return}
            history.setVideoProfile(id,value)
        }
    }
    // Changing resolution while temporarily limited must not erase a faster saved rate.
    func setResolution(_ lines:Int) {
        let rate=preferredQuality.limited(to:fpsLimit)==quality ? preferredQuality.rate:quality.rate
        if let next=PairVideo("\(lines)@\(rate)") {setQuality(next)}
    }
    func setQuality(_ value:PairVideo) {requestQuality(value,remember:true)}
    private func requestQuality(_ preference:PairVideo,remember:Bool) {
        guard canSetQuality,pendingQuality==nil,let link else{return}
        let value=preference.limited(to:fpsLimit)
        limitsChangedDuringRequest=false
        qualityError=""
        qualitySerial+=1
        let serial=qualitySerial
        guard link.send(DirectPacket(t:"videoConfig",n:serial,profile:value.wire)) else{return}
        pendingQuality=value;lastRequest=(value,remember ? preference:nil)
        qualityJob=Task { [weak self] in
            try? await Task.sleep(nanoseconds:8_000_000_000)
            guard !Task.isCancelled, let self, self.qualitySerial==serial else{return}
            self.expireQualityRequest()
        }
    }
    func expireQualityRequest() {
        guard pendingQuality != nil else{return}
        pendingQuality=nil
        qualityError="El otro equipo no confirmó la calidad. Vuelve a intentarlo."
        if limitsChangedDuringRequest {adaptQuality()}
    }
    private func adaptQuality() {
        guard canSetQuality else{return}
        fpsLimit=min(viewerLimit,hostLimit)
        // Use the screen cadence for high rates, including 90 fps on a 120 Hz display.
        media.renderLimit=quality.rate>60 ? viewerLimit:min(60,viewerLimit)
        if pendingQuality != nil {limitsChangedDuringRequest=true;return}
        // Supersede a timed-out request even if our last confirmed profile already fits.
        if lastRequest != nil || preferredQuality.limited(to:fpsLimit) != quality {
            requestQuality(preferredQuality,remember:false)
        }
    }
    func displayLimitChanged(_ limit:Int) {
        guard verifies,let link,link.videoSettings else{return}
        if creating {
            guard screen == .sharing,!switching,link.extendedFPS,hostLimit != limit else{return}
            hostLimit=limit
            enforceHostLimit(link)
            link.send(DirectPacket(t:"videoLimits",maxFPS:limit))
        } else if screen == .watching,viewerLimit != limit {
            viewerLimit=limit
            adaptQuality()
        }
    }
    private func configureVideo(_ packet:DirectPacket, link:DirectLink) {
        guard creating,link.videoSettings,let n=packet.n,n>0,n<=Int(Int32.max) else{return}
        guard screen == .sharing || screen == .joining,!switching,
              let value=PairVideo(packet.profile),
              value.rate <= (link.extendedFPS ? media.displayLimit:60) else {
            link.send(DirectPacket(t:"videoResult",n:n,profile:quality.wire,applied:false));return
        }
        // ScreenCaptureKit may still be applying an earlier request after the viewer times out.
        // Coalesce retries into a single pending value. Never update one stream concurrently.
        if qualityJob != nil {
            queuedVideo=DirectPacket(t:"videoConfig",n:n,profile:value.wire)
            return
        }
        applyHostVideo(value,link:link,request:n)
    }
    private func enforceHostLimit(_ link:DirectLink) {
        guard link.extendedFPS,screen == .sharing,!switching,qualityJob==nil,quality.rate>hostLimit else{return}
        applyHostVideo(quality.limited(to:hostLimit),link:link,request:nil)
    }
    private func applyHostVideo(_ value:PairVideo,link:DirectLink,request:Int?) {
        qualityJob=Task { [weak self] in
            guard let self,self.link===link else{return}
            let applied:Bool
            do {try await self.media.applyVideo(value);applied=true} catch {applied=false}
            guard self.link===link,!Task.isCancelled else{return}
            self.qualityJob=nil
            if applied {self.quality=value}
            if let request,!link.send(DirectPacket(t:"videoResult",n:request,profile:self.quality.wire,applied:applied)) {return}
            if let next=self.queuedVideo {
                self.queuedVideo=nil
                self.configureVideo(next,link:link)
            }
            if request != nil || applied {self.enforceHostLimit(link)}
        }
    }
    private func handle(_ packet:DirectPacket){
        guard verifies,let link else{return}
        switch packet.t {
        case "videoConfig":configureVideo(packet,link:link)
        case "videoLimits":
            // A display may change while the user is still reading the offer.
            guard !creating,link.extendedFPS,screen != .idle else{return}
            let limit=PairVideo.peerLimit(packet.maxFPS,extended:true)
            if hostLimit != limit {hostLimit=limit;adaptQuality()}
        case "videoResult":
            // A timeout unlocks the controls. Only the latest request may still be acknowledged.
            guard canSetQuality,let request=lastRequest,packet.n==qualitySerial else{return}
            qualityJob?.cancel();qualityJob=nil;pendingQuality=nil;lastRequest=nil
            let actual=PairVideo(packet.profile)
            if let actual {quality=actual}
            if packet.applied==true,actual==request.sent {
                qualityError=""
                if let preference=request.preference {
                    preferredQuality=preference
                    rememberVideo?(preference)
                }
            } else {
                qualityError="El equipo no pudo aplicar la calidad. Vuelve a intentarlo."
            }
            media.renderLimit=quality.rate>60 ? viewerLimit:min(60,viewerLimit)
            if limitsChangedDuringRequest {limitsChangedDuringRequest=false;adaptQuality()}
        case "offer":
            guard !creating,screen == .idle,let sdp=packet.sdp,let requested=packet.control,
                  (try? KiwyPairMedia.validate(sdp,allowControl:requested)) != nil,
                  !sdp.lowercased().contains(" typ relay") else{return stop(Issue.channel.localizedDescription)}
            self.requested=requested
            platform=["macos","android","windows"].contains(packet.platform ?? "") ? (packet.platform ?? ""):""
            hostLimit=PairVideo.peerLimit(packet.maxFPS,extended:link.extendedFPS)
            pendingSDP=sdp;screen = .offered;timeout()
            event?("offered")
        case "answer":
            guard creating,screen == .creating,let sdp=packet.sdp,!sdp.lowercased().contains(" typ relay")
            else{return stop(Issue.channel.localizedDescription)}
            screen = .joining
            mediaTask=Task { [weak self] in
                guard let self,self.link===link else{return}
                do {
                    try await self.media.finish(sdp:sdp)
                    guard self.link===link else{return}
                    self.screen = .sharing;self.mediaTimeout?.cancel();self.event?("sharing")
                    self.displayLimitChanged(self.media.displayLimit)
                } catch {if self.link===link {self.stop("No se pudo conectar la pantalla.")}}
            }
        case "file","fileBatch","batchAccept","pinRequired","pinReply","accept","chunk","ack","digest","saved","cancel":
            files.receive(packet,allowRequest:allowFiles)
        default:stop(Issue.channel.localizedDescription)
        }
    }
    private func observe(_ link:DirectLink){
        media.displayChanged={ [weak self] limit in self?.displayLimitChanged(limit) }
        media.ended={ [weak self,weak link] reason in
            if let self,let link,self.link===link {self.stop(reason)}
        }
        media.controlChanged={ [weak self,weak link] granted in
            guard let self,let link,self.link===link else{return}
            self.control=granted
            if self.media.controlPaused {self.event?("paused");return}
            if !granted {self.requested=false}
            self.event?(granted ? "granted":"revoked")
        }
    }
    private func timeout(){
        mediaTimeout?.cancel()
        mediaTimeout=Task { [weak self] in
            try? await Task.sleep(nanoseconds:90_000_000_000)
            if !Task.isCancelled {self?.stop("El otro equipo no completó la conexión de pantalla.")}
        }
    }
    func share(control:Bool,target:KiwyShareSource.Target?=nil,autoView:Bool=false){
        guard creating,verifies,let link,screen == .idle,!files.busy else{return}
        observe(link)
        requested=control;screen = .creating;notice=""
        mediaTask=Task { [weak self] in
            guard let self,self.link===link else{return}
            do {
                let sdp=try await self.media.offer(ice:link.ice,control:self.requested,target:target)
                guard self.link===link,link.verified else{return}
                let hasInput=sdp.contains("m=application ")
                guard !hasInput || self.requested else{
                    self.media.stop();self.screen = .idle;self.notice="Vuelve a elegir Solo imagen.";return
                }
                self.sharedTarget=self.media.sharedTarget
                self.timeout()
                self.hostLimit=self.media.displayLimit
                link.send(DirectPacket(t:"offer",sdp:sdp,control:hasInput,platform:"macos",
                                       autoView:autoView && hasInput ? true:nil,maxFPS:link.extendedFPS ? self.hostLimit:nil))
            } catch {
                guard self.link===link else{return}
                self.media.stop();self.screen = .idle;self.requested=false
                self.notice=(error as? AlertMessage)?.errorDescription ?? "No se compartió la pantalla."
            }
        }
    }
    func switchTarget(_ target:KiwyShareSource.Target){
        guard creating,verifies,let link,screen == .sharing,!switching,!files.busy,
              let current=sharedTarget,current != target else{return}
        switching=true;notice=""
        let hadControl=requested
        let resume=media.pauseForLocalPanel()
        mediaTask=Task { [weak self] in
            guard let self,self.link===link else{return}
            do {
                try await self.media.switchTarget(target)
                guard self.link===link else{return}
                guard link.verified,self.media.sharedTarget==target else{throw CancellationError()}
                self.sharedTarget=target
                resume()
                self.switching=false
                self.displayLimitChanged(self.media.displayLimit)
                if hadControl && !self.requested {
                    self.notice="Se retiró el control. La nueva vista es de solo imagen."
                }
            } catch {
                guard self.link===link else{return}
                self.stop((error as? AlertMessage)?.errorDescription ?? "Se cerró la sesión porque no se pudo cambiar la vista.")
            }
        }
    }
    func viewScreen(){
        guard !creating,verifies,let link,screen == .offered,let sdp=pendingSDP,!files.busy else{return}
        observe(link)
        pendingSDP=nil;screen = .joining
        mediaTask=Task { [weak self] in
            guard let self,self.link===link else{return}
            do {
                let reply=try await self.media.answer(sdp:sdp,ice:link.ice,touchOnly:self.platform=="android")
                guard self.link===link,link.send(DirectPacket(t:"answer",sdp:reply)) else{return}
                self.screen = .watching;self.mediaTimeout?.cancel();self.event?("watching")
                self.preferredQuality=self.quality
                self.quality = .automatic
                self.viewerLimit=self.media.displayLimit
                self.adaptQuality()
            } catch {if self.link===link {self.stop("No se pudo presentar la pantalla.")}}
        }
    }
    func revoke(){
        guard verifies else{return}
        requested=false;control=false;media.revokeControl()
    }
    func stop(_ reason:String=""){
        let old=link;link=nil;recordID=nil
        qualityJob?.cancel();qualityJob=nil;pendingQuality=nil;quality = .automatic
        qualityError="";rememberVideo=nil;lastRequest=nil;queuedVideo=nil;qualitySerial=0
        negotiation?.cancel();negotiation=nil
        mediaTimeout?.cancel();mediaTimeout=nil
        mediaTask?.cancel();mediaTask=nil
        preferredQuality = .automatic;limitsChangedDuringRequest=false
        fpsLimit=60;viewerLimit=60;hostLimit=60
        media.displayChanged=nil;media.controlChanged=nil;media.ended=nil;media.stop()
        files.stop();old?.close()
        phase = .entry;notice=reason;screen = .idle
        sharedTarget=nil;switching=false
        input="";code="";check="";expiry=nil;confirmed=false
        requested=false;control=false;platform="";pendingSDP=nil
        if old != nil {event?(reason.isEmpty ? "closed":"error")}
    }
}
