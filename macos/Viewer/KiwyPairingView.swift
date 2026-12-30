import AppKit
import SwiftUI
import CoreImage
import CoreImage.CIFilterBuiltins

// This transport is deliberately isolated from Tailscale cookies and grants.
private final class PairAPI: NSObject, URLSessionTaskDelegate {
    struct Reply: Decodable {
        let token, code, invite, status, peer, check, peerPlatform, sdp: String?
        let ice: [KiwyICE]?
        let expires: Int?
        let peerControl: Bool?
    }
    let origin: URL
    private lazy var http: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.httpCookieStorage = nil
        c.urlCredentialStorage = nil
        c.urlCache = nil
        c.timeoutIntervalForResource = 10
        return URLSession(configuration:c, delegate:self, delegateQueue:nil)
    }()
    init(origin: URL) { self.origin = origin }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
    func post(_ route:String, _ data:[String:Any] = [:], token:String? = nil) async throws -> Reply {
        var r = URLRequest(url:origin.appendingPathComponent("v1/"+route))
        r.httpMethod = "POST"
        r.httpBody = try JSONSerialization.data(withJSONObject:data)
        r.setValue("application/json", forHTTPHeaderField:"Content-Type")
        if let token { r.setValue("Bearer "+token, forHTTPHeaderField:"Authorization") }
        let (bytes,response) = try await http.data(for:r)
        switch (response as? HTTPURLResponse)?.statusCode {
        case 200: break
        case 401,404: throw AlertMessage("La invitación no existe, venció o el otro equipo salió.")
        case 429: throw AlertMessage("Demasiadas solicitudes. Espera un minuto.")
        default: throw AlertMessage("El servidor no pudo completar la vinculación.")
        }
        guard bytes.count <= 98304 else { throw AlertMessage("Respuesta no válida.") }
        return try JSONDecoder().decode(Reply.self,from:bytes)
    }
    func close(_ token:String?) async {
        if let token { _ = try? await post("close",token:token) }
        http.invalidateAndCancel()
    }
}

enum KiwyInvitation {
    static func parse(_ raw:String) -> (URL,String?)? {
        let text=raw.trimmingCharacters(in:.whitespacesAndNewlines)
        guard text.count<=350, text.range(of:#"^https://[a-zA-Z0-9.-]+(?::[0-9]{1,5})?/?(?:#kiwy=(?:[a-zA-Z0-9_-]{32}|[0-9]{12}))?$"#,options:.regularExpression) != nil,
              var parts=URLComponents(string:text),let host=parts.host,!host.isEmpty,
              (1...65535).contains(parts.port ?? 443) else {return nil}
        let code=parts.fragment.map {String($0.dropFirst(5))}
        parts.fragment=nil
        parts.path=""
        guard let origin=parts.url else{return nil}
        return (origin,code)
    }
}

@MainActor
private final class PairSession: ObservableObject {
    @Published var server=""
    @Published var code=""
    @Published var name="Mac"
    @Published var notice=""
    @Published var running=false
    @Published var comparison=""
    @Published var peer=""
    @Published var approval=false
    @Published var invite=""
    @Published var digits=""
    @Published var sharing=false
    @Published var watching=false
    @Published var deadline:Date?
    @Published var canShare=false
    @Published var hosting=true
    @Published var available=false
    @Published var controlActive=false
    @Published var controlRequested=false
    @Published var screenOK=false
    @Published var accessOK=false
    @Published var otherPlatform=""
    private var expiry:Task<Void,Never>?
    let media=KiwyPairMedia()
    private var api:PairAPI?
    private var token:String?
    private var loop:Task<Void,Never>?
    private var generation=0
    private var requested=false
    private var approved=false
    private var startScreen=false
    var endpoint:String {api?.origin.absoluteString ?? ""}
    func start(host:Bool) {
        guard !running else{return}
        let text=code.trimmingCharacters(in:.whitespacesAndNewlines)
        guard let (origin,inline)=KiwyInvitation.parse(server),
              !host || inline==nil else { notice="Usa el origen HTTPS de tu servidor de vinculación.";return }
        let invitation=inline ?? text
        guard host || invitation.range(of:#"^(?:[0-9]{12}|[a-zA-Z0-9_-]{32})$"#,options:.regularExpression) != nil
        else {notice="Introduce 12 dígitos o pega la invitación en el campo del servidor.";return}
        let alias=name.trimmingCharacters(in:.whitespacesAndNewlines)
        guard (1...40).contains(alias.count) else {notice="Escribe un alias de hasta 40 caracteres.";return}
        let prompt=NSAlert()
        prompt.messageText="¿Confías en este servidor?"
        prompt.informativeText=origin.absoluteString+"\nVerifica el dominio con la otra persona. El servidor coordina la sesión y recibe tu alias y datos de red."
        prompt.addButton(withTitle:"Continuar")
        prompt.addButton(withTitle:"Cancelar")
        guard prompt.runModal() == .alertFirstButtonReturn else{return}
        generation+=1
        let run=generation
        let client=PairAPI(origin:origin)
        api=client
        server=origin.absoluteString
        code=""
        running=true
        notice="Contactando al servidor…"
        media.controlChanged={ [weak self] enabled in
            guard let self,self.generation==run else{return}
            self.controlActive=enabled
            if !enabled {self.controlRequested=false}
            self.notice=enabled ? "Control compartido durante esta sesión." : "Solo imagen. Se retiró el control."
        }
        media.ended={ [weak self] reason in
            guard let self, self.generation==run else{return}
            self.stop(reason)
        }
        loop=Task { [self] in
            do {
                var data:[String:Any]=["name":alias,"platform":"macos","control":true]
                if !host {data["code"]=invitation}
                let first=try await client.post(host ? "rooms":"join",data)
                guard let key=first.token, key.range(of:#"^[a-zA-Z0-9_-]{43}$"#,options:.regularExpression) != nil
                else {throw AlertMessage("Sesión no válida.")}
                guard run==generation else {await client.close(key);return}
                token=key
                if host {
                    guard let pin=first.code,let qr=first.invite,
                          pin.range(of:#"^[0-9]{12}$"#,options:.regularExpression) != nil,
                          qr.range(of:#"^[a-zA-Z0-9_-]{32}$"#,options:.regularExpression) != nil
                    else {throw AlertMessage("Invitación no válida.")}
                    digits=pin
                    invite=endpoint+"/#kiwy="+qr
                }
                var sent=false,received=false
                while generation==run {
                    try Task.checkCancellation()
                    let confirm=requested && !approved
                    let state=try await client.post(confirm ? "approve":"state",["received":received],token:key)
                    guard run==generation else{return}
                    if confirm {approved=true}
                    if !received {
                        guard let expires=state.expires,Double(expires)>Date().timeIntervalSince1970 else{throw AlertMessage("La sala venció.")}
                        let end=Date(timeIntervalSince1970:Double(expires))
                        if deadline != end {
                            let seconds=end.timeIntervalSinceNow
                            guard seconds>0,seconds<=1900 else{throw AlertMessage("La hora del servidor no coincide.")}
                            deadline=end
                            expiry?.cancel()
                            expiry=Task { [weak self] in
                                try? await Task.sleep(nanoseconds:UInt64(seconds*1e9))
                                if !Task.isCancelled,self?.generation==run {self?.stop("La sesión venció.")}
                            }
                        }
                    }
                    switch state.status {
                    case "waiting":
                        notice="Invitación de un solo uso. Comparte el QR o el servidor y el código."
                    case "verify","ready":
                        invite="";digits=""
                        guard let check=state.check, check.range(of:#"^[0-9]{6}$"#,options:.regularExpression) != nil,
                              let other=state.peer, !other.isEmpty, other.count<=64,
                              other.range(of:#"[\p{Cc}\p{Cf}]"#,options:.regularExpression)==nil,
                              let platform=state.peerPlatform, ["windows","macos","android"].contains(platform),
                              otherPlatform.isEmpty || otherPlatform==platform,
                              comparison.isEmpty || (comparison==check && peer==other)
                        else {throw AlertMessage("Cambió la identidad. Crea una nueva invitación.")}
                        peer=other;comparison=check;otherPlatform=platform
                        approval = !requested
                        if !approved {
                            notice="Compara los seis dígitos con la otra persona por un medio de confianza."
                        } else if state.status != "ready" {
                            notice="Esperando confirmación del otro equipo…"
                        } else if host && !sent {
                            if !canShare && !startScreen {
                                canShare=true
                                available=state.peerControl==true
                                permissions()
                                notice="El otro equipo aún no puede ver tu pantalla. Elige qué deseas permitir."
                            }
                            if startScreen {
                                canShare=false
                                notice="Elige qué pantalla quieres compartir."
                                let sdp=try await media.offer(ice:state.ice ?? [],control:controlRequested && state.peerControl==true)
                                try Task.checkCancellation()
                                _=try await client.post("signal",["type":"offer","sdp":sdp],token:key)
                                guard run==generation else{return}
                                sent=true;sharing=true
                                notice="Enviando la oferta de video…"
                            }
                        } else if !received,let sdp=state.sdp,!sdp.isEmpty {
                            if host {
                                try await media.finish(sdp:sdp)
                            } else {
                                guard state.peerControl==true || !sdp.contains("m=application") else {throw AlertMessage("El equipo no anunció compatibilidad de control.")}
                                notice="Preparando el visor…"
                                let reply=try await media.answer(sdp:sdp,ice:state.ice ?? [],touchOnly:otherPlatform=="android")
                                try Task.checkCancellation()
                                _=try await client.post("signal",["type":"answer","sdp":reply],token:key)
                            }
                            guard run==generation else{return}
                            expiry?.cancel();expiry=nil;deadline=nil
                            received=true
                            watching = !host
                            notice=controlActive ? "Control compartido durante esta sesión." : "Conexión de video establecida."
                        } else if !host && !received {
                            notice="Vinculación confirmada. Esperando que el otro equipo comparta pantalla…"
                        }
                    default: throw AlertMessage("Estado de vinculación no reconocido.")
                    }
                    try await Task.sleep(nanoseconds:1_500_000_000)
                }
            } catch {
                if generation==run {stop((error as? AlertMessage)?.errorDescription ?? "Se interrumpió la asistencia. Revisa el servidor y la conexión.")}
            }
        }
    }
    func approve(){approval=false;requested=true;notice="Confirmando…"}
    func permissions(){
        screenOK=CGPreflightScreenCaptureAccess()
        accessOK=AXIsProcessTrusted()
    }
    func share(control:Bool) {
        permissions()
        guard canShare,screenOK,!control || (available && accessOK) else{return}
        if control {
            let allow=NSAlert()
            allow.messageText="¿Permitir que "+peer+" controle esta Mac?"
            allow.informativeText="Podrá hacer clic, escribir y abrir archivos con tus permisos. Cierra datos privados. Elige una pantalla en el siguiente paso. Para cortar el control usa la barra de menús de Kiwy o pulsa Control + Mayús + F8."
            allow.addButton(withTitle:"Cancelar")
            allow.addButton(withTitle:"Permitir en esta sesión")
            let stamp=generation
            guard allow.runModal() == .alertSecondButtonReturn,generation==stamp,canShare else{return}
        }
        controlRequested=control
        canShare=false;startScreen=true
    }
    func revoke(){
        controlRequested=false
        media.revokeControl()
        controlActive=false
        notice="Control retirado. Puedes seguir compartiendo la imagen."
    }
    func stop(_ reason:String="Asistencia finalizada.") {
        generation+=1
        loop?.cancel();loop=nil
        expiry?.cancel();expiry=nil
        media.controlChanged=nil;media.ended=nil;media.stop()
        available=false;controlActive=false;controlRequested=false;otherPlatform=""
        if let api {let old=token;Task {await api.close(old)}}
        api=nil;token=nil;deadline=nil;running=false;approval=false
        comparison="";peer="";digits="";invite="";notice=reason
        canShare=false;startScreen=false;sharing=false;watching=false;approved=false;requested=false
    }
}

private struct AssistanceVideo:NSViewRepresentable {
    let canvas:NSView
    func makeNSView(context:Context)->NSView {canvas}
    func updateNSView(_ view:NSView,context:Context) {}
}

struct KiwyPairingView:View {
    let permission:(String)->Void
    @StateObject private var model=PairSession()
    @Environment(\.dismiss) private var dismiss
    private func qr(_ link:String)->NSImage? {
        let filter=CIFilter.qrCodeGenerator()
        filter.message=Data(link.utf8)
        filter.correctionLevel="M"
        guard let code=filter.outputImage else{return nil}
        let frame=code.extent.insetBy(dx:-4,dy:-4)
        let padded=code.composited(over:CIImage(color:.white).cropped(to:frame)).transformed(by:CGAffineTransform(scaleX:6,y:6))
        guard let image=CIContext().createCGImage(padded,from:padded.extent) else{return nil}
        return NSImage(cgImage:image,size:NSSize(width:190,height:190))
    }
    private var entry:some View {
        VStack(alignment:.leading,spacing:13){
            Picker("Qué quieres hacer",selection:$model.hosting) {
                Text("Compartir esta Mac").tag(true)
                Text("Conectarme a otro equipo").tag(false)
            }.pickerStyle(.segmented).labelsHidden().controlSize(.large)
            Guidance(text:model.hosting ?
                "Crea un QR de un solo uso. Tras verificar el otro equipo, tú decides si compartes la pantalla o también el control." :
                "Pega el enlace de invitación o escribe la dirección del servidor y los 12 dígitos del otro equipo.")
            VStack(alignment:.leading,spacing:6) {
                Text(model.hosting ? "Servidor de confianza":"Invitación o servidor de confianza").font(.headline)
                TextField("https://…",text:$model.server)
                    .accessibilityLabel(model.hosting ? "Servidor HTTPS de confianza":"Enlace de invitación o servidor HTTPS de confianza")
                if !model.hosting,KiwyInvitation.parse(model.server)?.1 == nil {
                    TextField("Código de 12 dígitos",text:$model.code)
                        .accessibilityLabel("Código de 12 dígitos si usas la dirección del servidor")
                }
                Text("Nombre visible").font(.headline).padding(.top,6)
                TextField("Mi Mac",text:$model.name).accessibilityLabel("Nombre que verá la otra persona")
            }.textFieldStyle(.roundedBorder).controlSize(.large)
            HStack(spacing:12) {
                Button(model.hosting ? "Crear invitación":"Unirme a la sesión"){model.start(host:model.hosting)}
                    .buttonStyle(KiwyAction())
                Label("La invitación vence en 3 minutos",systemImage:"clock").font(.callout).foregroundStyle(.secondary)
            }
        }.onChange(of:model.hosting){_ in model.code="";model.notice=""}
    }
    @ViewBuilder private func access(_ screen:Bool) -> some View {
        let setting=screen ? "Grabación de pantalla y del audio del sistema":"Accesibilidad"
        VStack(alignment:.leading,spacing:8) {
            SectionCaption(screen ? "Para compartir la pantalla":"Para permitir el control")
            Guidance(text:"Ve a Configuración del Sistema → Privacidad y seguridad → "+setting+". Activa Kiwy Remote, vuelve aquí y pulsa Comprobar. Si macOS pide reabrir la app, crea una nueva invitación después.")
            HStack {
                Button("Solicitar permiso"){permission(screen ? "screen":"control");model.permissions()}
                Button("Comprobar"){model.permissions()}
            }
        }.card()
    }
    @ViewBuilder private var active:some View {
        if !model.digits.isEmpty {
            HStack(spacing:22) {
                if let image=qr(model.invite) {
                    Image(nsImage:image).interpolation(.none).accessibilityLabel("QR temporal. Requiere confirmación antes de compartir.")
                }
                VStack(alignment:.leading,spacing:9) {
                    SectionCaption("Invitación de un solo uso")
                    Text(model.digits).font(.title.monospacedDigit()).textSelection(.enabled)
                        .accessibilityLabel(model.digits.map(String.init).joined(separator:" "))
                    Guidance(text:"Escanea en Android o pega el enlace en otra computadora. Tú decides si concedes control.")
                    Button("Copiar invitación") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(model.invite,forType:.string)
                    }
                }
            }
        }
        if !model.peer.isEmpty {
            HStack {
                Label(model.peer,systemImage:model.otherPlatform=="android" ? "iphone":"desktopcomputer").font(.headline)
                Spacer()
                if model.watching && model.otherPlatform=="android" {
                    AndroidGestureGuide(media:model.media,control:model.controlActive)
                }
                if model.sharing || model.watching {
                    StateBadge(text:model.controlActive ? "Ver y controlar":"Solo ver",
                               symbol:model.controlActive ? "cursorarrow":"eye",color:KiwyStyle.tint)
                }
            }
            if model.approval {
                Text(model.comparison).font(.largeTitle.monospacedDigit()).accessibilityLabel(model.comparison.map(String.init).joined(separator:" "))
                Button("Los seis dígitos coinciden"){model.approve()}.buttonStyle(KiwyAction())
            }
        }
        if model.canShare {
            if !model.screenOK {access(true)}
            else {
                Button("Solo ver · Elegir pantalla…"){model.share(control:false)}.buttonStyle(KiwyAction())
                if model.available {
                    if model.accessOK {
                        Button("Ver y controlar…"){model.share(control:true)}.controlSize(.large)
                        Guidance(text:"Permite usar el mouse y el teclado en tu sesión desbloqueada. Puedes retirar el control sin cortar la imagen.")
                    } else {access(false)}
                }
            }
        }
        if model.hosting && (model.controlRequested || model.controlActive) {
            Button("Retirar control",role:.destructive){model.revoke()}.controlSize(.large)
            Guidance(text:"También puedes usar el menú de Kiwy o Control + Mayús + F8.")
        }
        if model.watching {
            AssistanceVideo(canvas:model.media.view).frame(width:640,height:360).accessibilityLabel("Pantalla de "+model.peer)
            if model.controlActive && model.otherPlatform != "android" {
                Guidance(text:"Haz clic en la pantalla para usar el teclado. Pulsa "+(UserDefaults.standard.bool(forKey:"KiwyReleaseF9") ? "F9":"F8")+" para volver a los controles de Kiwy.")
            }
        }
        HStack {
            Text(model.endpoint).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
            Spacer()
            if let t=model.deadline {Text("Vence a las "+t.formatted(date:.omitted,time:.standard))}
        }.font(.callout).foregroundStyle(.secondary)
    }
    var body:some View {
        VStack(alignment:.leading,spacing:16) {
            HStack {
                RoleIcon(symbol:"person.2.wave.2")
                Text("Asistencia con servidor").font(.system(size:21,weight:.bold,design:.rounded)).accessibilityAddTraits(.isHeader)
                Spacer()
                Button(model.running ? "Terminar sesión":"Cerrar") {model.stop();dismiss()}.keyboardShortcut(.cancelAction)
            }
            if !model.notice.isEmpty {Notice(message:model.notice)}
            if model.running {active} else {entry}
        }.padding(22).frame(width:model.watching ? 692:550)
        .background(KiwyStyle.surface).tint(KiwyStyle.tint)
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)){_ in
            if model.canShare {model.permissions()}
        }
        .onDisappear {model.stop()}
        .onChange(of:model.notice) {text in
            if !text.isEmpty {
                NSAccessibility.post(element:NSApp as Any, notification:.announcementRequested,
                    userInfo:[.announcement:text,.priority:NSAccessibilityPriorityLevel.medium.rawValue])
            }
        }
    }
}
