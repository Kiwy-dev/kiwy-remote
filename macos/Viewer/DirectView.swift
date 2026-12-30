import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct DirectView:View {
    @StateObject private var model:DirectSession
    let permission:(String)->Void
    @Environment(\.dismiss) private var dismiss
    private final class Options:ObservableObject {
        private var cachedCode=""
        private var cachedImage:NSImage?
        func qr(_ code:String)->NSImage? {
            if code != cachedCode {
                cachedCode=code
                cachedImage=code.isEmpty ? nil:DirectQR.image(code)
            }
            return cachedImage
        }
        @Published var reading=false
        @Published var showShare=false
    }
    @StateObject private var options=Options()

    @MainActor init(role:DirectRole,permission:@escaping(String)->Void) {
        _model=StateObject(wrappedValue:DirectSession(role,manualHistory:.shared))
        self.permission=permission
    }
    private func end(){model.stop();dismiss()}
    private func loadQR(_ data:Data){
        guard !options.reading else{return}
        options.reading=true
        let step=model.phase,role=model.role
        Task {
            let result=await Task.detached(priority:.userInitiated){try DirectQR.read(data)}.result
            options.reading=false
            guard step==model.phase,role==model.role else{return}
            switch result {
            case .success(let text):insert(text)
            case .failure:model.notice="No pude leer el QR. Selecciona la imagen completa o pega el código."
            }
        }
    }
    private func insert(_ value:String){
        let text=value.trimmingCharacters(in:.whitespacesAndNewlines)
        guard text.utf8.count<=24576,text.hasPrefix(model.creating ? "K1A.":"K1O.") else{
            model.notice=model.creating ? "Pega la respuesta del otro equipo.":"Pega una invitación de Directo por QR."
            return
        }
        model.input=text;model.notice="Código cargado. Comprueba su procedencia antes de continuar."
    }
    private func paste(){
        let board=NSPasteboard.general
        if let text=board.string(forType:.string),!text.isEmpty {insert(text)}
        else if let data=board.data(forType:.png) ?? board.data(forType:.tiff) {loadQR(data)}
        else {model.notice="Copia primero el código o la imagen del QR."}
    }
    private func openQR(){
        let panel=NSOpenPanel()
        panel.title="Leer QR de una imagen"
        panel.prompt="Leer QR";panel.allowedContentTypes=[.png,.jpeg,.heic,.tiff]
        panel.canChooseDirectories=false;panel.allowsMultipleSelection=false
        guard panel.runModal() == .OK,let url=panel.url else{return}
        guard let props=try? url.resourceValues(forKeys:[.isRegularFileKey,.fileSizeKey]),
              props.isRegularFile==true,let size=props.fileSize,size<=16*1024*1024,
              let data=try? Data(contentsOf:url,options:.mappedIfSafe) else{
            model.notice="Elige una imagen de hasta 16 MB.";return
        }
        loadQR(data)
    }
    private func copy(_ image:NSImage?=nil) {
        let board=NSPasteboard.general
        board.clearContents()
        let ok:Bool
        if let image {ok=board.writeObjects([image])}
        else {ok=board.setString(model.code,forType:.string)}
        if ok {board.setData(Data(),forType:NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))}
        model.notice=ok ? (image==nil ? "Código copiado.": "QR copiado."):"No pude copiar al portapapeles."
    }

    var body:some View {
        VStack(alignment:.leading,spacing:0) {
            HStack(spacing:12) {
                RoleIcon(symbol:"qrcode")
                VStack(alignment:.leading,spacing:3) {
                    Text("Directo por QR").font(.system(size:23,weight:.bold,design:.rounded)).accessibilityAddTraits(.isHeader)
                    Text(subtitle).font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                if let end=model.expiry {
                    Text("Vence a las "+end.formatted(date:.omitted,time:.standard)).font(.callout.monospacedDigit())
                }
                Button(model.phase == .entry ? "Cerrar":"Terminar",action:end).controlSize(.large)
            }.padding(.horizontal,22).padding(.vertical,15)
            Divider()
            ScrollView {
                VStack(alignment:.leading,spacing:15) {
                    if !model.notice.isEmpty {Notice(message:model.notice)}
                    switch model.phase {
                    case .entry:entry
                    case .working:
                        HStack(spacing:12){ProgressView().controlSize(.small);Text("Espera un momento.")}
                    case .exchange:exchange
                    case .compare:comparison
                    case .ready:
                        DirectReady(model:model,files:model.files,permission:permission,showShare:$options.showShare,history:.shared,recordID:model.recordID)
                    }
                }.frame(maxWidth:.infinity,alignment:.leading).padding(22)
            }.id(model.phase)
        }.frame(width:706,height:model.phase == .entry ? 415 : (model.screen == .watching ? 590:505))
        .background(KiwyStyle.surface).tint(KiwyStyle.tint)
        .background(IncomingFileNotice(files:model.files,peer:{"Directo por QR"}))
        .interactiveDismissDisabled(model.phase != .entry)
        .onDisappear {_ = options.qr("");model.stop()}
        .onChange(of:model.phase){step in
            if step != .exchange {_ = options.qr("")}
            if step == .entry {options.showShare=false}
        }
        .onChange(of:model.notice){message in
            if !message.isEmpty {
                NSAccessibility.post(element:NSApp as Any,notification:.announcementRequested,
                    userInfo:[.announcement:message,.priority:NSAccessibilityPriorityLevel.medium.rawValue])
            }
        }
    }
    private var subtitle:String {
        switch model.phase {
        case .entry:return "1 de 3  ·  Invitación válida por 5 minutos"
        case .exchange,.working:return "2 de 3  ·  Intercambia los códigos"
        case .compare:return "3 de 3  ·  Verifica ambos equipos"
        case .ready:return "Conexión cifrada  ·  Solo esta sesión"
        }
    }
    private var entry:some View {
        VStack(alignment:.leading,spacing:14) {
            Picker("Cómo conectar",selection:$model.role) {
                Text("Crear invitación").tag(DirectRole.create)
                Text("Tengo una invitación").tag(DirectRole.join)
            }.pickerStyle(.segmented).labelsHidden().controlSize(.large)
                .onChange(of:model.role){_ in model.input="";model.notice=""}
            if model.creating {
                Guidance(text:"Envía el QR al otro equipo y pídele su respuesta. Tras verificar ambos equipos podrás compartir esta Mac o enviar archivos.")
            } else {
                Guidance(text:"Abre el QR o pega la invitación. Después envía tu respuesta a quien te invitó.")
                importCode
            }
            HStack(spacing:12) {
                Button(model.creating ? "Generar invitación":"Generar respuesta"){model.begin()}
                    .buttonStyle(KiwyAction()).disabled(options.reading || (!model.creating && model.input.isEmpty))
                Label("Tu pantalla sigue privada",systemImage:"lock").font(.callout).foregroundStyle(.secondary)
            }
            Divider()
            DisclosureGroup("Opciones de red") {
                Toggle("Consultar mi IP pública con Cloudflare (STUN)",isOn:$model.internet)
                    .frame(maxWidth:.infinity,alignment:.leading).padding(.vertical,4)
            }
            Guidance(text:model.internet ?
                "Cloudflare recibe tu IP para conectar redes distintas. Los códigos incluyen direcciones de red. Compártelos solo con personas de confianza." :
                "Sin consulta a Cloudflare. Útil en la misma red, aunque admite conexiones externas. Comparte los códigos solo con personas de confianza porque incluyen direcciones de red.")
        }
    }
    private var importCode:some View {
        VStack(alignment:.leading,spacing:9) {
            TextField(model.creating ? "Código de respuesta":"Código de invitación",text:$model.input)
                .textFieldStyle(.roundedBorder).controlSize(.large)
                .accessibilityLabel(model.creating ? "Código de respuesta":"Código de invitación")
            HStack(spacing:10) {
                Button(action:paste){Label("Pegar código o QR",systemImage:"doc.on.clipboard")}
                Button(action:openQR){Label("Abrir imagen…",systemImage:"photo")}
                if options.reading {ProgressView().controlSize(.small)}
            }.disabled(options.reading)
        }
    }
    private var exchange:some View {
        let image=options.qr(model.code)
        return HStack(alignment:.top,spacing:20) {
            if let image {
                VStack(spacing:14) {
                    Image(nsImage:image).resizable().interpolation(.none).scaledToFit().frame(width:268,height:268)
                        .accessibilityLabel(model.creating ? "QR de invitación":"QR de respuesta")
                    Button("Copiar imagen del QR"){copy(image)}
                }
            }
            VStack(alignment:.leading,spacing:13) {
                SectionCaption(model.creating ? "Envía la invitación":"Devuelve tu respuesta")
                Guidance(text:model.creating ?
                    "En el otro equipo, elige «Tengo una invitación». Abre el QR o pega el código y genera la respuesta." :
                    "Envíala al equipo que te invitó. Ahí deben pegarla o abrir tu QR y pulsar Conectar.")
                Button(action:{copy()}){Label(model.creating ? "Copiar invitación":"Copiar respuesta",systemImage:"doc.on.doc")}.buttonStyle(KiwyAction())
                if image==nil {Guidance(text:"El código es demasiado largo para un QR. Cópialo completo.")}
                Divider()
                if model.creating {
                    SectionCaption("Recibe la respuesta")
                    importCode
                    Button("Conectar"){model.apply()}.buttonStyle(KiwyAction()).disabled(options.reading || model.input.isEmpty)
                } else {
                    HStack{ProgressView().controlSize(.small);Text("Esperando conexión…")}
                    Guidance(text:"Deja esta ventana abierta. Si la red bloquea la conexión directa, prueba otra red.")
                }
            }
        }
    }
    private var comparison:some View {
        let groups=stride(from:0,to:model.check.count,by:4).map{String(model.check.dropFirst($0).prefix(4))}.joined(separator:"  ")
        return VStack(alignment:.leading,spacing:18) {
            SectionCaption("Compara los 20 caracteres")
            Guidance(text:"Lee los cinco grupos en voz alta por teléfono o en persona. Si uno cambia, termina la sesión. No uses el mismo chat por el que enviaste la invitación.")
            Text(groups).font(.system(size:28,weight:.semibold,design:.monospaced))
                .minimumScaleFactor(0.7).lineLimit(1).frame(maxWidth:.infinity).padding(.vertical,28)
                .foregroundStyle(KiwyStyle.onDark).background(KiwyStyle.ink,in:RoundedRectangle(cornerRadius:14))
                .accessibilityLabel(model.check.map(String.init).joined(separator:" "))
            HStack(spacing:14) {
                if model.confirmed {ProgressView().controlSize(.small);Text("Esperando que confirme el otro equipo…")}
                else {Button("Los cinco grupos coinciden"){model.confirm()}.buttonStyle(KiwyAction())}
                Button("No coinciden · Salir",role:.destructive,action:end)
            }
            Guidance(text:"Ningún equipo puede enviar archivos ni compartir su pantalla hasta que ambos confirmen.")
        }.card()
    }
}

private struct DirectCanvas:NSViewRepresentable {
    let view:NSView
    func makeNSView(context:Context)->NSView {view}
    func updateNSView(_ view:NSView,context:Context){}
}

private struct VideoSettingsMenu:View {
    @ObservedObject var model:DirectSession
    var body:some View {
        let value=model.pendingQuality ?? model.quality
        let size=value.lines==0 ? "Auto":"\(value.lines)p"
        let rate=value.rate==0 ? "Auto":"\(value.rate) fps"
        HStack(spacing:8) {
            Menu {
                Section("Resolución máxima") {
                    ForEach(PairVideo.resolutions,id:\.self) { lines in
                        Button {
                            model.setResolution(lines)
                        } label: {
                            Label(lines==0 ? "Automática":"\(lines)p",systemImage:lines==value.lines ? "checkmark":"rectangle")
                        }
                    }
                }
                Section("Fluidez · hasta \(model.fpsLimit) fps") {
                    ForEach(PairVideo.rates.filter { $0<=model.fpsLimit },id:\.self) { fps in
                        Button {
                            if let next=PairVideo("\(value.lines)@\(fps)") {model.setQuality(next)}
                        } label: {
                            Label(fps==0 ? "Automático":"\(fps) fps",systemImage:fps==value.rate ? "checkmark":"speedometer")
                        }
                    }
                }
            } label: {Label("Calidad · \(size) · \(rate)",systemImage:"slider.horizontal.3")}
            .fixedSize().disabled(model.pendingQuality != nil)
            .help("Ajusta el video recibido sin cambiar la pantalla física.")
            if model.pendingQuality != nil {ProgressView().controlSize(.small)}
            if !model.qualityError.isEmpty {Guidance(text:model.qualityError)}
        }
    }
}

struct DirectReady:View {
    @ObservedObject var model:DirectSession
    @ObservedObject var files:DirectFiles
    let permission:(String)->Void
    @Binding var showShare:Bool
    @ObservedObject var history:DirectHistory
    let recordID:UUID?
    // By code, removing a saved device must also end its automatic access.
    var setSaved:((DirectContact,Bool)->Void)?=nil
    private func savePreview(_ id:UUID){
        guard model.verifies,model.screen == .watching else{return}
        let alert=NSAlert()
        alert.messageText="¿Guardar una miniatura en esta Mac?"
        alert.informativeText="Se guardará una imagen pequeña del próximo cuadro de la pantalla remota. Podría incluir datos privados. Puedes eliminarla desde Equipos guardados."
        alert.addButton(withTitle:"Cancelar");alert.addButton(withTitle:"Guardar miniatura")
        guard alert.runModal() == .alertSecondButtonReturn,model.verifies,model.screen == .watching else{return}
        model.media.viewedThumbnail { data in
            guard model.verifies,model.screen == .watching else{return}
            guard let data else{model.notice="Espera a que la imagen esté visible e inténtalo de nuevo.";return}
            history.preview(id,data)
            model.notice=history.error.isEmpty ? "Miniatura guardada en esta Mac.":history.error
        }
    }
    private final class Permissions:ObservableObject {
        @Published var screenOK=false
        @Published var accessOK=false
    }
    @StateObject private var permissions=Permissions()
    private func refresh(){
        permissions.screenOK=CGPreflightScreenCaptureAccess();permissions.accessOK=AXIsProcessTrusted()
    }
    private func send(){
        let resume=model.media.pauseForLocalPanel()
        defer {resume()}
        let panel=NSOpenPanel()
        panel.canChooseDirectories=false;panel.allowsMultipleSelection=files.canBatch
        panel.title=files.canBatch ? "Enviar archivos":"Enviar un archivo"
        panel.message="El otro equipo verá el nombre y tamaño. Solo se enviará lo que acepte."
        panel.prompt="Proponer envío"
        guard panel.runModal() == .OK,!panel.urls.isEmpty,model.allowFiles else{return}
        files.choose(panel.urls)
    }
    var body:some View {
        VStack(alignment:.leading,spacing:15) {
            if let item=history.entries.first(where:{$0.id==recordID}),item.controlDisplay==nil {
                HStack {
                    Button {
                        if let setSaved {setSaved(item,!item.saved)} else {history.setSaved(item.id,!item.saved)}
                    } label:{
                        Label(item.saved ? "Guardado":(item.number==nil ? "Guardar en historial":"Guardar equipo"),systemImage:item.saved ? "star.fill":"star")
                    }
                    if item.saved,model.screen == .watching {Button("Guardar miniatura…"){savePreview(item.id)}}
                    Spacer()
                    if item.number==nil {Text("Código de un solo uso").font(.callout).foregroundStyle(.secondary)}
                }
            }
            // A decision about files must not wait below the video.
            let first=files.reviewingOfferID != nil || files.pinRequest != nil || (model.screen == .watching && files.incomingOfferID != nil)
            if first {transfers}
            screen
            if !first && (model.allowFiles || files.busy || files.lastSaved != nil) {transfers}
        }
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)){_ in
            if showShare {refresh()}
        }
    }
    @ViewBuilder private var screen:some View {
        switch model.screen {
        case .idle:
            if model.creating {
                VStack(alignment:.leading,spacing:13) {
                    HStack {
                        RoleIcon(symbol:"rectangle.on.rectangle")
                        VStack(alignment:.leading,spacing:5){
                            SectionCaption("Tu pantalla sigue privada")
                            Guidance(text:"Comparte una pantalla o solo una ventana.")
                        }
                        Spacer()
                        Button(showShare ? "Ocultar opciones":"Compartir pantalla…"){
                            showShare.toggle();if showShare {refresh()}
                        }.disabled(!model.screenAvailable).controlSize(.large)
                    }
                    if showShare {
                        Divider()
                        if !permissions.screenOK {guide(true)}
                        else {
                            Guidance(text:"Solo imagen")
                            HStack(spacing:10) {
                                Button("Elegir pantalla…"){model.share(control:false)}
                                    .buttonStyle(KiwyAction()).disabled(!model.screenAvailable)
                                ShareTargetPicker(model:model,files:files,windowsOnly:true)
                            }
                            if !permissions.accessOK {guide(false)}
                            else {
                                Button("Elegir pantalla con control…"){model.share(control:true)}
                                    .controlSize(.large).disabled(!model.screenAvailable)
                                Guidance(text:"El otro equipo podrá usar el mouse y el teclado y modificar archivos durante esta sesión. Cierra primero cualquier contenido privado.")
                            }
                        }
                    }
                    if !model.screenAvailable && !files.preparing {
                        Guidance(text:model.independentScreen ? "Responde primero la solicitud de archivos para compartir pantalla.":"Termina la transferencia antes de compartir pantalla.")
                    }
                }.card()
            } else {
                HStack {
                    RoleIcon(symbol:"display")
                    Guidance(text:"Para ver la pantalla del otro equipo, pídele que elija Compartir pantalla. También puedes enviar archivos.")
                }.card()
            }
        case .creating,.joining:
            HStack {ProgressView().controlSize(.small);Text("Conectando la pantalla…");Spacer();revoke;stopScreen("Cancelar pantalla")}.card()
        case .sharing:
            VStack(alignment:.leading,spacing:12) {
                HStack(spacing:12) {
                    RoleIcon(symbol:"rectangle.on.rectangle")
                    VStack(alignment:.leading,spacing:5) {
                        if model.switching {
                            SectionCaption("Cambiando vista…")
                        } else if case .window=model.sharedTarget {
                            SectionCaption("Compartiendo una ventana")
                        } else {
                            SectionCaption(model.control ? "El otro equipo controla esta Mac":"Compartiendo la pantalla")
                        }
                        if model.media.controlPaused {
                            Guidance(text:"Control en pausa. Solo se reanuda en la pantalla autorizada cuando se cierran los paneles locales.")
                        } else if !model.requested {
                            Guidance(text:model.canStopScreen ? "Solo imagen.":"Solo imagen. Para dejar de compartir, termina la sesión.")
                        } else if !model.control {
                            Guidance(text:"Esperando que se active el control.")
                        }
                    }
                }
                HStack(spacing:10) {
                    ShareTargetPicker(model:model,files:files,windowsOnly:false)
                    if model.switching {ProgressView().controlSize(.small)}
                    revoke
                    stopScreen("Dejar de compartir")
                }
                if model.requested || model.control {
                    Guidance(text:model.canStopScreen ? "«Retirar control» o Control + Mayús + F8 desactivan el control. Solo podrás darlo de nuevo si vuelves a compartir y lo autorizas en esta Mac.":"«Retirar control» o Control + Mayús + F8 desactivan el control por el resto de esta sesión.")
                    if history.entries.contains(where:{$0.id==recordID && $0.controlDisplay != nil}) {
                        Guidance(text:"Para quitar el acceso en futuras conexiones, ve a Equipos.")
                    }
                }
                if !model.screenAvailable && !files.preparing {
                    Guidance(text:model.independentScreen ? "Responde la solicitud de archivos para cambiar de vista.":"Termina la transferencia para cambiar de vista.")
                }
            }.card()
        case .offered:
            VStack(alignment:.leading,spacing:12) {
                SectionCaption("El otro equipo ofrece su pantalla")
                if model.platform=="android" && model.requested {
                    Guidance(text:"Podrás tocar y deslizar en las apps de Android con el mouse o el trackpad. Pulsa "+releaseKey+" para volver a Kiwy.")
                } else {
                    Guidance(text:model.requested ? "Permitirá usar el teclado y mouse en esta sesión. Para salir del control, pulsa "+releaseKey+".":"La sesión es de solo imagen.")
                }
                if !model.screenAvailable {Guidance(text:"Finaliza o cancela la transferencia para continuar.")}
                HStack(spacing:10) {
                    Button(model.requested ? "Aceptar pantalla y control":"Ver pantalla"){model.viewScreen()}
                        .buttonStyle(KiwyAction()).disabled(!model.screenAvailable)
                    stopScreen("Rechazar pantalla")
                }
            }.card()
        case .watching:
            VStack(alignment:.leading,spacing:9) {
                HStack {
                    if model.canSetQuality {VideoSettingsMenu(model:model)}
                    Spacer()
                    stopScreen("Dejar de ver")
                }
                // Keep the progress and its Cancel button in sight, above the picture.
                if transferring {VStack(alignment:.leading,spacing:8) {activity}.card()}
                if model.platform=="android" {
                    HStack {
                        AndroidGestureGuide(media:model.media,control:model.control)
                        Guidance(text:model.control ? "Pulsa "+releaseKey+" para volver a Kiwy.":"Solo imagen.")
                        Spacer();revoke
                    }
                }
                DirectCanvas(view:model.media.view).aspectRatio(660.0/380.0,contentMode:.fit).frame(maxWidth:.infinity)
                    .accessibilityLabel("Pantalla del equipo verificado")
                if model.platform != "android" {
                    HStack {
                        Guidance(text:model.control ? "Haz clic en la imagen para controlar. Pulsa "+releaseKey+" para volver.":"Solo imagen.")
                        Spacer();revoke
                    }
                }
            }
        }
    }
    private var releaseKey:String {UserDefaults.standard.bool(forKey:"KiwyReleaseF9") ? "F9":"F8"}
    @ViewBuilder private var revoke:some View {
        if model.control || model.requested {
            Button(model.creating ? "Retirar control":"Dejar de controlar",role:.destructive){model.revoke()}.controlSize(.large)
        }
    }
    // Ends only the screen. Transfers have their own Cancel button.
    @ViewBuilder private func stopScreen(_ title:String)->some View {
        if model.canStopScreen {
            Button(title,role:.destructive){model.stopScreen()}.controlSize(.large)
                .help("Termina solo la pantalla. La sesión y los archivos continúan.")
        }
    }
    @ViewBuilder private func guide(_ screen:Bool)->some View {
        let setting=screen ? "Grabación de pantalla y del audio del sistema":"Accesibilidad"
        Guidance(text:(screen ? "Para mostrar tu monitor":"Solo para dar control")+", ve a Configuración del Sistema → Privacidad y seguridad → "+setting+". Activa Kiwy Remote y vuelve a comprobar. Si macOS pide reabrir Kiwy, necesitarás una nueva invitación.")
        HStack {
            Button("Solicitar permiso"){permission(screen ? "screen":"control");refresh()}
            Button("Comprobar"){refresh()}
        }
    }
    private var transfers:some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                RoleIcon(symbol:"doc.on.doc")
                VStack(alignment:.leading,spacing:4) {
                    SectionCaption("Archivos cifrados")
                    Guidance(text:(files.streaming ? "Hasta 300 GB por archivo.":"El otro equipo admite hasta 25 MiB.")+" Quien recibe elige dónde guardarlo.")
                }
                Spacer()
                if let token=files.incomingOfferID,files.reviewingOfferID==nil {
                    Button("Revisar envío"){files.reviewOffer(token)}.buttonStyle(KiwyAction())
                } else {
                    Button(files.preparing ? "Preparando…" : (files.canBatch ? "Enviar archivos…":"Enviar archivo…"),action:send)
                        .buttonStyle(KiwyAction()).disabled(!model.allowFiles || files.preparing || files.outgoing != nil || files.sendingBatch != nil || files.incomingOfferID != nil)
                }
            }
            if let token=files.reviewingOfferID {
                Divider()
                if model.creating && model.requested {Guidance(text:"Control en pausa mientras eliges qué guardar.")}
                ReceiveSelection(files:files).background(RevealFileReview()).id(token)
            } else if files.awaitingPIN {
                Guidance(text:"Esperando el NIP en el equipo que envía…")
            }
            if let id=files.pinRequest {
                TransferPINRequest(files:files,id:id).id(id)
            }
            if transferring && model.screen != .watching {
                Divider()
                activity
            }
            if !files.notice.isEmpty {Guidance(text:files.notice)}
            if let url=files.lastSaved {
                Text(url.path).textSelection(.enabled).font(.callout)
                Button("Mostrar en Finder"){NSWorkspace.shared.activateFileViewerSelecting([url])}.disabled(!model.allowFiles)
            }
        }.card()
    }
    private var transferring:Bool {
        files.outgoing != nil || files.sendingBatch != nil || (files.incoming != nil && files.destination != nil)
    }
    @ViewBuilder private var activity:some View {
        if let file=files.incoming,let url=files.destination {
            Text("Recibiendo "+file.label).font(.headline).textSelection(.enabled)
            Text(url.path).font(.callout).textSelection(.enabled)
            progress(file,completed:files.received)
        }
        if let batch=files.sendingBatch,files.outgoing==nil {
            HStack {
                Text("Esperando selección de "+String(files.offeredCount)+" archivos…")
                Spacer()
                Button("Cancelar"){files.cancel(batch)}
            }
        }
        if let file=files.outgoing {
            Text("Enviando "+file.label).font(.headline)
            if !files.accepted {Guidance(text:"Esperando que lo acepten…")}
            progress(file,completed:files.sent)
        }
    }
    private func progress(_ file:DirectFile,completed:Int)->some View {
        HStack {
            ProgressView(value:Double(completed),total:Double(file.size)).accessibilityLabel("Transferencia de "+file.name)
            Text(String(completed*100/file.size)+" %").monospacedDigit()
            Button("Cancelar"){files.cancel(file.id)}
        }
    }
}

@MainActor private struct ShareTargetPicker:View {
    typealias Target=KiwyShareSource.Target
    @ObservedObject var model:DirectSession
    @ObservedObject var files:DirectFiles
    let windowsOnly:Bool
    private final class Panel:ObservableObject {
        @Published var showing=false
        @Published var choices:[(target:Target,title:String)]=[]
        @Published var selected:Target?
        @Published var message=""
        var resume:(@MainActor ()->Void)?
    }
    @StateObject private var panel=Panel()
    private var available:Bool {
        model.screenAvailable && model.creating && !model.switching &&
        model.screen == (windowsOnly ? .idle:.sharing)
    }
    private func closePanel(){
        guard let finish=panel.resume else{return}
        panel.resume=nil;panel.showing=false;panel.selected=nil;panel.choices=[];panel.message=""
        finish()
    }
    private func apply(){
        guard available,let selected=panel.selected,selected != model.sharedTarget,
              panel.choices.contains(where:{$0.target==selected}) else{return}
        // Acquire the switch's pause before the sheet releases its own.
        if windowsOnly {model.share(control:false,target:selected)}
        else {model.switchTarget(selected)}
        panel.showing=false
    }
    private func load() async {
        do {
            let items=try await KiwyShareSource.targets()
            guard !Task.isCancelled,panel.showing else{return}
            panel.choices=items.filter { item in
                if case .window=item.target {return true}
                return !windowsOnly
            }
            if panel.choices.isEmpty {panel.message="Abre una ventana en otra app y vuelve a intentarlo."}
        } catch {
            guard !Task.isCancelled,panel.showing else{return}
            panel.message=(error as? AlertMessage)?.errorDescription ?? "No se pudieron consultar las ventanas."
        }
    }
    var body:some View {
        Button(windowsOnly ? "Elegir ventana…":"Cambiar vista…"){
            guard available,!panel.showing,panel.resume==nil else{return}
            panel.resume=model.media.pauseForLocalPanel()
            panel.showing=true
        }.controlSize(.large).disabled(!available)
            .sheet(isPresented:$panel.showing,onDismiss:closePanel) {
                VStack(alignment:.leading,spacing:14) {
                    SectionCaption(windowsOnly ? "Compartir una ventana":"Cambiar vista")
                    if model.requested {
                        Guidance(text:"Las ventanas son de solo imagen. El control se reanuda al volver a la pantalla autorizada. Elegir otra pantalla lo retira por esta sesión.")
                    } else {
                        Guidance(text:"El otro equipo solo verá lo que elijas. Cierra primero cualquier contenido privado.")
                    }
                    if !panel.message.isEmpty {
                        Notice(message:panel.message)
                    } else if panel.choices.isEmpty {
                        ProgressView("Buscando ventanas…").frame(maxWidth:.infinity)
                    } else {
                        List(panel.choices,id:\.target,selection:$panel.selected){item in
                            HStack {
                                if case .window=item.target {
                                    Image(systemName:"macwindow").accessibilityLabel("Ventana")
                                } else {
                                    Image(systemName:"display").accessibilityLabel("Pantalla")
                                }
                                Text(item.title).lineLimit(2).help(item.title)
                                if item.target==model.sharedTarget {
                                    Spacer()
                                    Text("Actual").font(.caption)
                                }
                            }.padding(.vertical,3).tag(item.target)
                        }.frame(height:195).accessibilityLabel("Vistas disponibles")
                    }
                    HStack {
                        Spacer()
                        Button("Cancelar"){panel.showing=false}.keyboardShortcut(.cancelAction)
                        Button(windowsOnly ? "Compartir ventana":"Cambiar vista",action:apply)
                            .buttonStyle(KiwyAction()).disabled(!available || panel.selected==nil || panel.selected==model.sharedTarget)
                    }
                }.padding(20).frame(width:420).background(KiwyStyle.surface)
                .task {await load()}
            }
            .onChange(of:available){if !$0 {panel.showing=false}}
            .onDisappear(perform:closePanel)
    }
}

private struct TransferPINRequest:View {
    @ObservedObject var files:DirectFiles
    let id:String
    private final class Input:ObservableObject {@Published var value=""}
    @StateObject private var input=Input()
    var body:some View {
        VStack(alignment:.leading,spacing:8){
            Guidance(text:"El equipo receptor solicita su NIP de Kiwy para este envío. Escríbelo solo si reconoces ese equipo.")
            HStack {
                SecureField("NIP de archivos",text:$input.value).textFieldStyle(.roundedBorder)
                Button("Continuar"){
                    files.submitPIN(input.value,id:id);input.value=""
                }.disabled(!TransferPIN.isValid(input.value))
            }
        }.onDisappear{input.value=""}
    }
}
