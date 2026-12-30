import Foundation
import Combine

class QuickPolicy:NSObject,URLSessionTaskDelegate,@unchecked Sendable {
    func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,
                    newRequest request:URLRequest,completionHandler:@escaping(URLRequest?)->Void){completionHandler(nil)}
}

private struct QuickMessage:Decodable {
    let t:String
    let id,tag,rid,code,reason:String?
    let peer:QuickPeer?
}

/// Connection trust and main-display control are separate grants. Only the
/// receiving Mac can remember a grant after verification of this exact call.
@MainActor final class QuickSession:ObservableObject {
    enum Stage {case idle,connecting,listening,calling,ring,accepting,negotiating,live}
    @Published private(set) var stage=Stage.idle
    @Published private(set) var number=""
    @Published private(set) var previewNumber:String?
    @Published private(set) var progress=""
    @Published private(set) var background=false
    private var previewTag:String?
    private let preferences:UserDefaults?
    private static let backgroundKey="KiwyQuickBackgroundIdentity"
    private static let pausedKey="KiwyQuickPaused"
    var foregroundEnabled:Bool {
        preferences != nil && preferences?.bool(forKey:Self.pausedKey) != true &&
        QuickIdentity.origin(origin)==QuickIdentity.defaultOrigin && previewTag != nil
    }
    var foregroundVisible=true
    private static let concealKey="KiwyHideFixedID"
    @Published private(set) var hideFixed=false
    @Published private(set) var temporaryUntil:Date?
    // A temporary number is never a fallback for the permanent identity or vice versa.
    // Keep it out of the accessibility tree, selection and copy actions as well.
    var displayedNumber:String? {
        if temporary {return stage == .listening && !number.isEmpty ? number:nil}
        if hideFixed {return nil}
        return number.isEmpty ? previewNumber:number
    }
    func concealFixed(_ value:Bool) {
        guard !temporary,stage == .idle || stage == .listening else{return}
        preferences?.set(value,forKey:Self.concealKey)
        hideFixed=value
        if value {dial=""}
    }
    private var expiryTask:Task<Void,Never>?
    var temporary:Bool {temporaryUntil != nil}
    @Published private(set) var codeOccupied=false
    @Published private(set) var retrying=false
    private var retryTask:Task<Void,Never>?,probeTask:Task<Void,Never>?
    private var failures=0
    // The window supplies its unlock check. Never start a fresh registration
    // while the session is locked, after a pause, or in an alternative mode.
    var mayRestore:()->Bool={true}
    private var wantsListener:Bool {background || (foregroundVisible && foregroundEnabled)}
    @Published private(set) var automatic=false
    private(set) var localTag:String?
    @Published private(set) var peer:QuickPeer?
    @Published private(set) var activeOrigin=""
    @Published var origin="" {
        didSet { if origin != oldValue {cancelRetry();previewNumber=nil;previewTag=nil;background=false} }
    }
    @Published var name="Mi Mac"
    @Published var dial=""
    @Published var notice=""
    @Published private(set) var recordID:UUID?
    let direct:DirectSession
    let history:DirectHistory
    private let credential:QuickCredential
    private let makePolicy:()->QuickPolicy
    private var session:URLSession?,socket:URLSessionWebSocketTask?
    private var listenTask:Task<Void,Never>?,timeout:Task<Void,Never>?
    private var expectedTag:String?,rid:String?,requestedID:String?
    private var callee=false
    var receiver:Bool {callee}
    private var pendingControl:(rid:String,binding:QuickBinding,display:String)?
    private var open=false
    private var sent=false
    private var exchanged=false
    var event:((String)->Void)?

    init(history:DirectHistory,credential:QuickCredential=QuickDeviceCredential(),preferences:UserDefaults?=nil,pinStore:TransferPIN?=nil,policy:@escaping()->QuickPolicy={QuickPolicy()}) {
        direct=DirectSession(.create,pinStore:pinStore)
        self.history=history;self.credential=credential;self.preferences=preferences;makePolicy=policy
        hideFixed=preferences?.bool(forKey:Self.concealKey) ?? false
        direct.event={ [weak self] event in self?.handleDirect(event) }
        direct.files.trustedSender={ [weak self] in
            guard let self,self.stage == .live,let peer=self.peer else{return false}
            return self.permitsAutomatic(peer)
        }
    }
    private let storageError="No se pudo abrir la identidad cifrada. Desbloquea esta Mac y vuelve a intentarlo. Si restauraste el archivo en otra Mac, olvida el código en Ajustes para generar otro."
    func setBackground(_ value:Bool){
        guard !temporary else{return}
        guard stage == .idle || stage == .listening else{return}
        if value {
            if previewTag==nil {prepareNumber()}
            guard let previewTag else{return}
            preferences?.set(previewTag,forKey:Self.backgroundKey)
            preferences?.removeObject(forKey:Self.pausedKey)
            background=true
            if stage == .idle {enable()}
        } else {
            pauseReception()
            if stage == .listening {stop()}
        }
    }
    private func pauseReception(){
        cancelRetry()
        preferences?.removeObject(forKey:Self.backgroundKey)
        preferences?.set(true,forKey:Self.pausedKey)
        background=false
    }
    // Derive the public number without starting a network connection. Trust is
    // scoped to the current identity, even before its first successful hello.
    func prepareNumber(){
        guard stage == .idle,let host=QuickIdentity.origin(origin) else{return}
        do {
            let tag=QuickIdentity.tag(try credential.loadOrCreate(origin:host))
            previewTag=tag;previewNumber=QuickIdentity.number(tag)
            background=preferences?.string(forKey:Self.backgroundKey)==tag
            history.invalidateLocalIdentity(origin:host,keeping:tag)
        } catch {previewTag=nil;previewNumber=nil;background=false;notice=storageError}
    }
    func activateCode(){
        guard stage == .idle else{return}
        preferences?.removeObject(forKey:Self.pausedKey)
        enable()
    }
    func enable(){
        guard stage == .idle else{return}
        cancelRetry()
        beginListening()
    }
    // Register a disposable id for one incoming connection. It never replaces
    // the stored credential, history binding or unattended grant.
    func startTemporary(duration:TimeInterval=600){
        guard stage == .idle || stage == .listening, duration>=1,duration<=600 else{return}
        if !temporary {concealFixed(true)}
        dial=""
        stop()
        beginListening(temporaryDuration:duration)
    }
    func returnToFixed(){
        guard temporary,stage == .listening || stage == .ring || stage == .calling else{return}
        let resume=wantsListener
        stop()
        if resume {
            retrying=true
            restoreListener()
        }
    }
    func rotateCode(expectedNumber:String){
        guard !temporary,stage == .idle || stage == .listening,
              let host=QuickIdentity.origin(origin),let currentTag=previewTag,
              previewNumber==expectedNumber else{return}
        do {
            let fresh=try credential.rotate(origin:host,expectedTag:currentTag)
            let tag=QuickIdentity.tag(fresh)
            stop()
            previewTag=tag;previewNumber=QuickIdentity.number(tag)
            history.invalidateLocalIdentity(origin:host,keeping:tag)
            if background {preferences?.set(tag,forKey:Self.backgroundKey)}
            activateCode()
        } catch {notice="No se pudo cambiar el código. Desbloquea esta Mac y vuelve a intentarlo."}
    }
    private func beginListening(temporaryDuration:TimeInterval?=nil){
        guard stage == .idle else{return}
        guard let normalized=QuickIdentity.origin(origin),var url=URLComponents(string:normalized) else{
            notice="Ingresa solo el origen HTTPS de un servidor de Kiwy de confianza.";return
        }
        let alias=name.trimmingCharacters(in:.whitespacesAndNewlines)
        guard QuickIdentity.validName(alias) else{notice="Usa un nombre de 1 a 48 caracteres.";return}
        url.scheme="wss";url.path="/v2/live"
        guard let endpoint=url.url else{return}
        do {
            let secret=try temporaryDuration == nil ? credential.loadOrCreate(origin:normalized) : QuickIdentity.generate()
            guard DirectFile.validSHA(secret) else{throw CocoaError(.fileReadCorruptFile)}
            let tag=QuickIdentity.tag(secret)
            if temporaryDuration == nil && background && tag != previewTag {
                setBackground(false);prepareNumber()
                notice="Cambió el código de esta Mac. Vuelve a activar las solicitudes en segundo plano."
                return
            }
            if let seconds=temporaryDuration {
                guard QuickIdentity.number(tag) != previewNumber else{notice="Prueba generar otro código temporal.";return}
                let deadline=Date().addingTimeInterval(seconds)
                temporaryUntil=deadline
                expiryTask=Task { [weak self] in
                    try? await Task.sleep(nanoseconds:UInt64(seconds*1_000_000_000))
                    guard !Task.isCancelled,let self,self.temporaryUntil==deadline else{return}
                    self.returnToFixed()
                }
            }
            expectedTag=tag
            stage = .connecting;notice="";activeOrigin=normalized;origin=normalized;name=alias
            let config=URLSessionConfiguration.ephemeral
            config.httpShouldSetCookies=false;config.httpCookieStorage=nil;config.urlCredentialStorage=nil
            config.urlCache=nil;config.timeoutIntervalForRequest=30
            let client=URLSession(configuration:config,delegate:makePolicy(),delegateQueue:nil)
            let ws=client.webSocketTask(with:endpoint)
            ws.maximumMessageSize=32768
            session=client;socket=ws;ws.resume()
            limit(25)
            let publicName=temporaryDuration == nil ? alias:"Asistencia temporal"
            send(["t":"hello","key":secret,"platform":"macos","name":publicName,"recover":"1"])
            listenTask=Task { [weak self] in
                do {
                    while !Task.isCancelled {
                        let message=try await ws.receive()
                        guard let self,self.socket===ws,!self.open else{return}
                        guard case .string(let text)=message,text.utf8.count<=32768,
                              let parsed=try? JSONDecoder().decode(QuickMessage.self,from:Data(text.utf8)) else{
                            self.stop("El servidor envió datos incompatibles.");return
                        }
                        self.receive(parsed)
                    }
                } catch {
                    if let self,self.socket===ws,!self.open {
                        if self.exchanged {self.retireSocket()}
                        else {self.transportLost("Se perdió la conexión al servidor. Revisa el dominio, el certificado y tu red.")}
                    }
                }
            }
        } catch {notice=storageError}
    }
    @discardableResult func forgetNumber()->Bool{
        guard stage == .idle,let host=QuickIdentity.origin(origin) else{return false}
        do {
            try credential.forget(origin:host)
            setBackground(false)
            previewNumber=nil;previewTag=nil
            history.invalidateLocalIdentity(origin:host)
            notice="Se eliminó el código de esta Mac. Al activarlo se generará otro."
            return true
        } catch {notice="No se pudo borrar la identidad local de esta Mac.";return false}
    }
    private func send(_ fields:[String:String],complete:Bool=false) {
        guard let ws=socket,let data=try? JSONSerialization.data(withJSONObject:fields,options:[.withoutEscapingSlashes]),
              data.count<=32768,let text=String(data:data,encoding:.utf8) else{
            if !open {stop("No se pudo enviar la solicitud.")};return
        }
        Task { [weak self] in
            do {try await ws.send(.string(text))}
            catch {if let self,self.socket===ws,!self.open {self.transportLost("No se pudo contactar al servidor.")}}
            if complete,let self,self.socket===ws {self.retireSocket()}
        }
    }
    // A deliberate click can register this Mac and place one call. Never
    // replay a pending dial after a cancellation or a failed registration.
    func connect(){
        guard temporary || !hideFixed else{return}
        if stage == .listening {call();return}
        guard stage == .idle,let id=DirectContact.number(dial) else{return}
        requestedID=id
        enable()
        if stage == .idle {requestedID=nil}
    }
    func call(){
        guard stage == .listening,temporary || !hideFixed else{return}
        if let deadline=temporaryUntil,Date()>=deadline {returnToFixed();return}
        guard let id=DirectContact.number(dial),id != number,id != previewNumber else{notice="Escribe los 12 dígitos de otro equipo.";return}
        requestedID=id;stage = .calling;notice="";limit(65)
        send(["t":"call","id":id])
    }
    func reconnect(_ item:DirectContact){
        guard !temporary,!hideFixed else{return}
        guard item.saved,let id=item.number,let host=item.origin,let tag=item.tag,
              QuickIdentity.number(tag)==id,history.contact(host,id)?.tag==tag else{return}
        dial=id
        if stage == .listening && host==activeOrigin {call();return}
        guard stage == .idle else{notice="Desconéctate antes de cambiar de servidor.";return}
        origin=host;connect()
    }
    func canEnableTrust(_ item:DirectContact)->Bool {
        guard !temporary,!hideFixed,item.canTrust,let binding=item.binding,activeOrigin==binding.origin,
              localTag==binding.localTag,number==binding.localNumber else{return false}
        if stage == .listening {return true}
        return stage == .live && recordID==item.id && direct.verifies &&
               direct.screen == .idle && !direct.requested && !direct.control
    }
    @discardableResult func setTrust(_ item:DirectContact,enabled:Bool)->Bool {
        guard !enabled || canEnableTrust(item) else{return false}
        guard enabled else{
            return retire(item){history.setTrust(item.id,enabled:false,binding:item.binding)}
        }
        let ok=history.setTrust(item.id,enabled:true,binding:item.binding)
        if !ok {notice="No se pudo guardar el cambio de confianza en esta Mac."}
        return ok
    }
    @discardableResult func setSaved(_ item:DirectContact,_ value:Bool)->Bool {
        if value {return history.setSaved(item.id,true)}
        return retire(item){history.setSaved(item.id,false)}
    }
    @discardableResult func forget(_ item:DirectContact)->Bool {
        retire(item){history.forget(item.id)}
    }
    // Every way of removing a device ends what its grant allowed right now.
    // Sessions with other devices, manual ones and temporary codes continue.
    private func retire(_ item:DirectContact,_ save:()->Bool)->Bool {
        let current=history.entries.first(where:{$0.id==item.id}) ?? item
        let related = !temporary && peer != nil && current.number==peer?.id && current.origin==activeOrigin
        let granted=current.trusted
        let ends=related && (callee ? granted || automatic : stage == .live && granted && current.controlDisplay != nil)
        let saved=save()
        if related {pendingControl=nil}
        // The disk may still hold the old grant. Stay paused, even after a relaunch.
        if !saved && granted {pauseReception()}
        let problem=granted ? "El acceso se retiró, pero no se pudo guardar el cambio. La recepción quedó en pausa. Comprueba el disco antes de reactivarla." :
            "No se pudo guardar el cambio en esta Mac."
        if ends {finishRevoked(saved ? "":problem)}
        else if !saved {
            if granted,!temporary,stage == .listening || (stage == .connecting && requestedID==nil) {stop(problem)}
            else {notice=problem}
        }
        return saved
    }
    private func finishRevoked(_ message:String){
        if !open,let rid,socket != nil {
            send(["t":"cancel","rid":rid])
            if wantsListener {reset(message.isEmpty ? "Se retiró el acceso. Solicitud cancelada.":message)}
            else {stop(message)}
        } else {endSession(message)}
    }
    private func trusts(_ peer:QuickPeer)->Bool {
        guard let localTag,QuickIdentity.number(localTag)==number else{return false}
        return history.isTrusted(origin:activeOrigin,localTag:localTag,peer:peer)
    }
    private func rule(for peer:QuickPeer)->QuickSessionPolicy {
        QuickSessionPolicy(incoming:callee,temporary:temporary,trusted:trusts(peer),automatic:automatic,
                           negotiating:stage == .negotiating,exchanged:exchanged,verified:direct.verifies)
    }
    private func permitsAutomatic(_ peer:QuickPeer)->Bool {rule(for:peer).mayAuto}
    private let permissionNotice="Desbloquea esta Mac y comprueba los permisos de Grabación de pantalla y Accesibilidad. La pantalla sigue privada."
    func allowControl(for expected:QuickPeer){
        guard !temporary,callee,stage == .ring || stage == .live,let rid,peer==expected,let localTag,
              let binding=QuickBinding(origin:activeOrigin,localTag:localTag,peer:expected),
              binding.localNumber==number,direct.screen == .idle,
              stage == .live ? direct.screenAvailable : !direct.files.busy else{return}
        guard let display=PairControlSafety.readyMainDisplay() else{notice=permissionNotice;return}
        pendingControl=(rid,binding,display.uuid)
        if stage == .ring {accept()} else {startAuthorizedControl()}
    }
    private func startAuthorizedControl(){
        let grant=pendingControl
        pendingControl=nil
        guard callee,stage == .live,direct.screenAvailable,direct.screen == .idle,
              let peer,let rid,let recordID,let localTag,
              let binding=QuickBinding(origin:activeOrigin,localTag:localTag,peer:peer),
              binding.localNumber==number else{return}
        if let grant {
            guard grant.rid==rid,grant.binding==binding else{return}
            guard PairControlSafety.readyMainDisplay()?.uuid==grant.display else{notice=permissionNotice;return}
            guard history.authorizeControl(recordID,binding:binding,display:grant.display) else{
                notice="No se pudo guardar el permiso. La pantalla sigue privada.";return
            }
        } else if !automatic {return}
        guard permitsAutomatic(peer),let item=history.contact(activeOrigin,peer.id),item.id==recordID,
              let approved=item.controlDisplay else{return}
        guard let display=PairControlSafety.readyMainDisplay(),display.uuid==approved else{
            notice="La pantalla principal autorizada no está disponible. "+permissionNotice;return
        }
        notice=""
        direct.share(control:true,target:.display(display.id),autoView:true)
    }
    func accept(){
        guard stage == .ring,let rid else{return}
        if let deadline=temporaryUntil,Date()>=deadline {returnToFixed();return}
        stage = .accepting;limit(15)
        send(["t":"accept","rid":rid])
    }
    func reject(){
        guard stage == .ring,let rid else{return}
        send(["t":"reject","rid":rid])
        reset("Solicitud rechazada.")
    }
    func cancel(){
        if let rid,!open,socket != nil {send(["t":"cancel","rid":rid]);reset("Solicitud cancelada.")}
        else if callee {endSession()}
        else {stop()}
    }
    private func receive(_ msg:QuickMessage) {
        probeTask?.cancel();probeTask=nil
        switch msg.t {
        case "hello":
            guard stage == .connecting,let id=msg.id,let tag=msg.tag,tag==expectedTag,QuickIdentity.number(tag)==id else{
                stop("El servidor no confirmó la identidad de esta Mac.");return
            }
            failures=0
            timeout?.cancel();number=id;expectedTag=nil;localTag=tag
            if !temporary {
                previewNumber=id;previewTag=tag
                history.invalidateLocalIdentity(origin:activeOrigin,keeping:tag)
            }
            stage = .listening
            if let deadline=temporaryUntil,Date()>=deadline {returnToFixed();return}
            event?("number")
            if let requestedID {dial=requestedID;self.requestedID=nil;call()}
        case "ring","calling":
            if let deadline=temporaryUntil,Date()>=deadline {returnToFixed();return}
            let incoming=msg.t=="ring"
            guard let callID=msg.rid,DirectFile.validID(callID),rid==nil,
                  let other=msg.peer,other.valid,other.id != number,
                  incoming ? stage == .listening : (stage == .calling && other.id==requestedID) else{
                if incoming,let other=msg.rid,DirectFile.validID(other),other != rid {send(["t":"reject","rid":other])}
                return
            }
            if let pinned=history.contact(activeOrigin,other.id),pinned.tag != other.tag {
                send(["t":incoming ? "reject":"cancel","rid":callID])
                reset("Cambió la identidad del número. Comprueba con la otra persona y olvida el registro anterior solo si confías en el cambio.")
                return
            }
            rid=callID;peer=other;callee=incoming;notice=""
            stage=incoming ? .ring:.calling;limit(60)
            if incoming,permitsAutomatic(other) {
                automatic=true
                accept()
                event?("automatic")
            } else {event?(msg.t)}
        case "accepted":
            guard let rid,msg.rid==rid,let peer,
                  (callee ? stage == .accepting : stage == .calling) else{return}
            if stage == .calling,let deadline=temporaryUntil,Date()>=deadline {returnToFixed();return}
            if automatic && !permitsAutomatic(peer) {cancel();return}
            stage = .negotiating
            progress=callee ? "Buscando una ruta directa…":"Esperando la invitación del otro equipo…"
            limit(35)
            direct.role=callee ? .create:.join
            if callee {direct.begin()}
        case "offer":
            guard stage == .negotiating,!callee,let rid,msg.rid==rid,!sent,direct.phase == .entry,
                  let code=msg.code else{return}
            do {_=try DirectCode.parse(code)}
            catch {stop(error.localizedDescription);return}
            progress="Buscando una ruta directa…";limit(30)
            direct.input=code;direct.begin()
        case "answer":
            guard stage == .negotiating,callee,let rid,msg.rid==rid,sent,direct.phase == .exchange,
                  let code=msg.code else{return}
            progress="Abriendo el canal cifrado…";limit(50)
            exchanged=true;direct.input=code;direct.apply()
            if direct.phase == .exchange {endSession("La respuesta no pertenece a esta invitación.")}
        case "end":
            guard !open,let rid,msg.rid==rid else{return}
            // The other peer can finish signaling before DTLS opens locally.
            if exchanged && (msg.reason=="complete" || msg.reason=="offline") {return}
            let reason=["rejected":"El otro equipo rechazó la solicitud.","offline":"El otro equipo se desconectó.",
                        "timeout":"El otro equipo no respondió a tiempo.","cancelled":"Se canceló la conexión."]
            reset(reason[msg.reason ?? ""] ?? "La solicitud terminó.")
        case "error":
            let reasons=["offline":"El equipo no está disponible. Pídele que active su código en Inicio o en Por código.",
                         "busy":"El otro equipo está ocupado.","limit":"Demasiadas solicitudes. Espera un minuto.",
                         "duplicate":"El número ya está conectado en otra sesión.","invalid":"Revisa el número y el nombre.",
                         "expired":"La solicitud venció.","unavailable":"El servicio no está disponible."]
            let reason=reasons[msg.reason ?? ""] ?? "El servidor no pudo conectar los equipos."
            if msg.reason=="duplicate" {
                transportLost("El servidor aún marca este código como ocupado. Reintenta en un momento o usa QR. Tus equipos siguen guardados.",duplicate:true)
            } else if number.isEmpty {stop(reason)} else {reset(reason)}
        case "ping":send(["t":"pong"])
        default:break
        }
    }
    private func handleDirect(_ eventName:String) {
        guard let rid,let peer else{return}
        switch eventName {
        case "invite","reply":
            guard stage == .negotiating,!sent,callee==(eventName=="invite") else{return}
            sent=true
            if callee {progress="Esperando la respuesta del otro equipo…";limit(35)}
            else {exchanged=true;progress="Abriendo el canal cifrado…";limit(50)}
            send(["t":callee ? "offer":"answer","rid":rid,"code":direct.code])
        case "open":
            guard stage == .negotiating,sent,!open,direct.creating==callee else{return}
            guard rule(for:peer).mayOpen else{finishRevoked("La conexión ya no está autorizada.");return}
            open=true;progress="Verificando la conexión…";limit(15)
            send(["t":"done","rid":rid],complete:true)
            direct.confirm()
        case "verified":
            guard open,stage == .negotiating else{return}
            // Check the grant again before entering the session or touching history.
            let outcome=rule(for:peer)
            guard outcome.mayFinish else{finishRevoked("Se retiró la confianza. Conexión finalizada.");return}
            timeout?.cancel();stage = .live
            if outcome.mayRemember {
                recordID=history.record(origin:activeOrigin,peer:peer,localTag:localTag)
                if !callee,let recordID { direct.restoreVideo(from:history,id:recordID) }
                startAuthorizedControl()
            }
            event?("verified")
        case "error","closed":endSession(direct.notice)
        default:event?(eventName)
        }
    }
    private func limit(_ seconds:UInt64){
        timeout?.cancel()
        timeout=Task { [weak self] in
            try? await Task.sleep(nanoseconds:seconds*1_000_000_000)
            guard !Task.isCancelled,let self,self.stage != .live else{return}
            if self.stage == .connecting {
                self.transportLost("El servidor tardó demasiado en activar el código.")
            } else {
                self.endSession(self.stage == .negotiating && self.exchanged ? DirectCode.Issue.noRoute.localizedDescription :
                    "No se recibió respuesta a tiempo. Comprueba que Kiwy esté abierto en ambos equipos y vuelve a intentarlo.")
            }
        }
    }
    static func retryDelay(_ count:Int,duplicate:Bool)->UInt64? {
        // An actual second copy must not keep challenging a healthy listener.
        if duplicate && count>=2 {return nil}
        return [3,10,30,60,120][min(count,4)]
    }
    private func cancelRetry(){
        retryTask?.cancel();retryTask=nil
        retrying=false;failures=0;codeOccupied=false
    }
    // A request that reached the fixed ID and failed before going live.
    private var failedIncoming:Bool {callee && !temporary && stage != .live}
    private func transportLost(_ message:String,duplicate:Bool=false,explain:Bool=false){
        let count=failures,host=activeOrigin,tag=previewTag
        let eligible=wantsListener && (stage == .connecting || stage == .listening || failedIncoming)
        stop(message)
        codeOccupied=duplicate
        guard eligible,let tag,let delay=Self.retryDelay(count,duplicate:duplicate) else{return}
        failures=count+1;retrying=true
        notice=duplicate ? "Comprobando si quedó una conexión anterior. Kiwy reintentará en \(delay) s." :
            (explain ? message+" Kiwy volverá a recibir solicitudes en \(delay) s." : "Se perdió la conexión. Kiwy reintentará en \(delay) s.")
        retryTask=Task { [weak self] in
            try? await Task.sleep(nanoseconds:delay*1_000_000_000)
            guard !Task.isCancelled,let self,self.retrying,self.stage == .idle,
                  self.wantsListener,self.origin==host,self.previewTag==tag else{return}
            self.restoreListener()
        }
    }
    private func restoreListener(){
        guard mayRestore() else{notice="La recepción se reanudará al desbloquear la Mac.";return}
        retryTask?.cancel();retryTask=nil;retrying=false;codeOccupied=false
        beginListening()
    }
    func prepareForSleep(){
        guard stage == .listening || (stage == .connecting && requestedID==nil) else{return}
        if temporary && !wantsListener {stop();return}
        guard wantsListener else{return}
        // Best effort before network interfaces go down. An unexpected loss
        // can still leave a stale registration at a legacy coordinator.
        stop()
        retrying=true
        notice="La recepción se reanudará al despertar la Mac."
    }
    func restartListener(){
        guard stage == .listening || stage == .idle else{return}
        stop()
        activateCode()
    }
    // Check the actual signaling path once after wake. A healthy listener
    // stays registered. Never replay a call, file or screen permission.
    func checkListener(){
        guard wantsListener,mayRestore() else{return}
        if stage == .idle && retrying {restoreListener();return}
        guard stage == .listening,let ws=socket,probeTask==nil else{return}
        probeTask=Task { [weak self] in
            try? await Task.sleep(nanoseconds:9_000_000_000)
            guard !Task.isCancelled,let self,self.socket===ws else{return}
            self.probeTask=nil
            if self.stage == .listening {self.transportLost("El servidor no respondió al despertar la Mac.")}
        }
        send(["t":"ping"])
    }
    private func retireSocket(){
        probeTask?.cancel();probeTask=nil
        listenTask?.cancel();listenTask=nil
        socket?.cancel(with:.normalClosure,reason:nil);socket=nil
        session?.invalidateAndCancel();session=nil
    }
    private func reset(_ message:String) {
        pendingControl=nil
        timeout?.cancel();timeout=nil;expectedTag=nil
        automatic=false;progress="";rid=nil;requestedID=nil;peer=nil;sent=false;exchanged=false;callee=false;open=false
        direct.stop();recordID=nil
        stage=socket==nil ? .idle:.listening;notice=message
        if let deadline=temporaryUntil,Date()>=deadline {returnToFixed();return}
        if !message.isEmpty {event?("error")}
    }
    // Restore only the listener. A new call must revalidate any saved grant.
    func endSession(_ message:String=""){
        if failedIncoming,!message.isEmpty {transportLost(message,explain:true);return}
        let resume=wantsListener && (stage == .live || failedIncoming)
        stop(message)
        guard resume else{return}
        // While locked, retrying stays set and checkListener resumes later.
        retrying=true
        restoreListener()
        if !message.isEmpty {notice=notice.isEmpty ? message:message+" "+notice}
    }
    func stop(_ message:String=""){
        if temporary {dial=""}
        expiryTask?.cancel();expiryTask=nil;temporaryUntil=nil
        cancelRetry()
        retireSocket();number="";activeOrigin="";localTag=nil
        reset(message)
        if message.isEmpty {event?("closed")}
    }
    deinit {expiryTask?.cancel();retryTask?.cancel();probeTask?.cancel();listenTask?.cancel();timeout?.cancel();socket?.cancel();session?.invalidateAndCancel()}
}
