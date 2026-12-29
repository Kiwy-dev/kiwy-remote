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
    @Published private(set) var automatic=false
    private(set) var localTag:String?
    @Published private(set) var peer:QuickPeer?
    @Published private(set) var activeOrigin=""
    @Published var origin="" {
        didSet { if origin != oldValue {previewNumber=nil;previewTag=nil;background=false} }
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
        direct.event={ [weak self] event in self?.handleDirect(event) }
        direct.files.trustedSender={ [weak self] in
            guard let self,self.stage == .live,let peer=self.peer else{return false}
            return self.permitsAutomatic(peer)
        }
    }
    private let storageError="No se pudo abrir la identidad cifrada. Desbloquea esta Mac y vuelve a intentarlo. Si restauraste el archivo en otra Mac, olvida el código en Ajustes para generar otro."
    func setBackground(_ value:Bool){
        guard stage == .idle || stage == .listening else{return}
        if value {
            if previewTag==nil {prepareNumber()}
            guard let previewTag else{return}
            preferences?.set(previewTag,forKey:Self.backgroundKey)
            preferences?.removeObject(forKey:Self.pausedKey)
            background=true
            if stage == .idle {enable()}
        } else {
            preferences?.removeObject(forKey:Self.backgroundKey)
            preferences?.set(true,forKey:Self.pausedKey)
            background=false
            if stage == .listening {stop()}
        }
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
        guard let normalized=QuickIdentity.origin(origin),var url=URLComponents(string:normalized) else{
            notice="Ingresa solo el origen HTTPS de un servidor de Kiwy de confianza.";return
        }
        let alias=name.trimmingCharacters(in:.whitespacesAndNewlines)
        guard QuickIdentity.validName(alias) else{notice="Usa un nombre de 1 a 48 caracteres.";return}
        url.scheme="wss";url.path="/v2/live"
        guard let endpoint=url.url else{return}
        do {
            let secret=try credential.loadOrCreate(origin:normalized)
            guard DirectFile.validSHA(secret) else{throw CocoaError(.fileReadCorruptFile)}
            let tag=QuickIdentity.tag(secret)
            if background && tag != previewTag {
                setBackground(false);prepareNumber()
                notice="Cambió el código de esta Mac. Vuelve a activar las solicitudes en segundo plano."
                return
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
            send(["t":"hello","key":secret,"platform":"macos","name":alias])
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
                        else {self.stop("Se perdió la conexión al servidor. Revisa el dominio, el certificado y tu red.")}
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
            catch {if let self,self.socket===ws,!self.open {self.stop("No se pudo contactar al servidor.")}}
            if complete,let self,self.socket===ws {self.retireSocket()}
        }
    }
    // A deliberate click can register this Mac and place one call. Never
    // replay a pending dial after a cancellation or a failed registration.
    func connect(){
        if stage == .listening {call();return}
        guard stage == .idle,let id=DirectContact.number(dial) else{return}
        requestedID=id
        enable()
        if stage == .idle {requestedID=nil}
    }
    func call(){
        guard stage == .listening else{return}
        guard let id=DirectContact.number(dial),id != number else{notice="Escribe los 12 dígitos de otro equipo.";return}
        requestedID=id;stage = .calling;notice="";limit(65)
        send(["t":"call","id":id])
    }
    func reconnect(_ item:DirectContact){
        guard item.saved,let id=item.number,let host=item.origin,let tag=item.tag,
              QuickIdentity.number(tag)==id,history.contact(host,id)?.tag==tag else{return}
        dial=id
        if stage == .listening && host==activeOrigin {call();return}
        guard stage == .idle else{notice="Desconéctate antes de cambiar de servidor.";return}
        origin=host;connect()
    }
    func canEnableTrust(_ item:DirectContact)->Bool {
        guard item.canTrust,let binding=item.binding,activeOrigin==binding.origin,
              localTag==binding.localTag,number==binding.localNumber else{return false}
        if stage == .listening {return true}
        return stage == .live && recordID==item.id && direct.verifies &&
               direct.screen == .idle && !direct.requested && !direct.control
    }
    @discardableResult func setTrust(_ item:DirectContact,enabled:Bool)->Bool {
        guard !enabled || canEnableTrust(item) else{return false}
        let ok=history.setTrust(item.id,enabled:enabled,binding:item.binding)
        if !enabled,recordID==item.id,item.controlDisplay != nil,stage == .live {
            if ok {endSession()}
            else {stop("No se pudo retirar el acceso. El código quedó en pausa.");setBackground(false)}
        }
        if !ok {notice="No se pudo guardar el cambio de confianza en esta Mac."}
        return ok
    }
    private func permitsAutomatic(_ peer:QuickPeer)->Bool {
        guard callee,let localTag,QuickIdentity.number(localTag)==number else{return false}
        return history.isTrusted(origin:activeOrigin,localTag:localTag,peer:peer)
    }
    private let permissionNotice="Desbloquea esta Mac y comprueba los permisos de Grabación de pantalla y Accesibilidad. La pantalla sigue privada."
    func allowControl(for expected:QuickPeer){
        guard callee,stage == .ring || stage == .live,let rid,peer==expected,let localTag,
              let binding=QuickBinding(origin:activeOrigin,localTag:localTag,peer:expected),
              binding.localNumber==number,direct.screen == .idle,!direct.files.busy else{return}
        guard let display=PairControlSafety.readyMainDisplay() else{notice=permissionNotice;return}
        pendingControl=(rid,binding,display.uuid)
        if stage == .ring {accept()} else {startAuthorizedControl()}
    }
    private func startAuthorizedControl(){
        let grant=pendingControl
        pendingControl=nil
        guard callee,stage == .live,direct.verifies,direct.screen == .idle,!direct.files.busy,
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
        stage = .accepting;limit(15)
        send(["t":"accept","rid":rid])
    }
    func reject(){
        guard stage == .ring,let rid else{return}
        send(["t":"reject","rid":rid])
        reset("Solicitud rechazada.")
    }
    func cancel(){
        if let rid,!open {send(["t":"cancel","rid":rid]);reset("Solicitud cancelada.")}
        else {stop()}
    }
    private func receive(_ msg:QuickMessage) {
        switch msg.t {
        case "hello":
            guard stage == .connecting,let id=msg.id,let tag=msg.tag,tag==expectedTag,QuickIdentity.number(tag)==id else{
                stop("El servidor no confirmó la identidad de esta Mac.");return
            }
            timeout?.cancel();number=id;previewNumber=id;previewTag=tag;expectedTag=nil;localTag=tag
            history.invalidateLocalIdentity(origin:activeOrigin,keeping:tag)
            stage = .listening;event?("number")
            if let requestedID {dial=requestedID;self.requestedID=nil;call()}
        case "ring","calling":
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
            if direct.phase == .exchange {stop("La respuesta no pertenece a esta invitación.")}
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
            if number.isEmpty || msg.reason=="duplicate" {stop(reason)} else {reset(reason)}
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
            guard stage == .negotiating,sent,!open else{return}
            open=true;progress="Verificando la conexión…";limit(15)
            send(["t":"done","rid":rid],complete:true)
            direct.confirm()
        case "verified":
            guard open,stage == .negotiating else{return}
            timeout?.cancel();stage = .live
            if automatic && !permitsAutomatic(peer) {stop("Se retiró la confianza. Conexión finalizada.");return}
            recordID=history.record(origin:activeOrigin,peer:peer,localTag:localTag)
            startAuthorizedControl()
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
            if self.stage == .negotiating && self.exchanged {
                self.stop(DirectCode.Issue.noRoute.localizedDescription)
            } else {
                self.stop("No se recibió respuesta a tiempo. Comprueba que Kiwy esté abierto en ambos equipos y vuelve a intentarlo.")
            }
        }
    }
    private func retireSocket(){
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
        if !message.isEmpty {event?("error")}
    }
    // Restore only the listener. A new call must revalidate any saved grant.
    func endSession(_ message:String=""){
        let resume=stage == .live && (background || (foregroundVisible && foregroundEnabled))
        stop(message)
        if resume {enable()}
    }
    func stop(_ message:String=""){
        retireSocket();number="";activeOrigin="";localTag=nil
        reset(message)
        if message.isEmpty {event?("closed")}
    }
    deinit {listenTask?.cancel();timeout?.cancel();socket?.cancel();session?.invalidateAndCancel()}
}
