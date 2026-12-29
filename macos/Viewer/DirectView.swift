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

struct DirectReady:View {
    @ObservedObject var model:DirectSession
    @ObservedObject var files:DirectFiles
    let permission:(String)->Void
    @Binding var showShare:Bool
    @ObservedObject var history:DirectHistory
    let recordID:UUID?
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
        let panel=NSOpenPanel()
        panel.canChooseDirectories=false;panel.allowsMultipleSelection=false
        panel.title="Enviar un archivo al equipo verificado"
        panel.message="La otra persona verá el nombre y tamaño. El contenido solo se enviará cuando lo acepte y Kiwy comprobará su integridad antes de guardarlo."
        panel.prompt="Proponer envío"
        guard panel.runModal() == .OK,let url=panel.url,model.allowFiles else{return}
        files.choose(url)
    }
    private func accept(_ file:DirectFile){
        let panel=NSSavePanel()
        panel.nameFieldStringValue=file.name
        panel.directoryURL=try? ReceiveFolders.standard.resolve(nil)
        panel.canCreateDirectories=true
        panel.message="Elige un nombre nuevo. Kiwy verificará el contenido antes de guardarlo y no lo abrirá."
        panel.prompt="Aceptar y guardar"
        let choice=panel.runModal()
        guard let current=files.incoming,current.id==file.id,model.allowFiles else{return}
        if choice == .OK,let url=panel.url {files.accept(url)}
        else{files.cancel(file.id)}
    }
    var body:some View {
        VStack(alignment:.leading,spacing:15) {
            if let item=history.entries.first(where:{$0.id==recordID}) {
                HStack {
                    Button {history.setSaved(item.id,!item.saved)} label:{
                        Label(item.saved ? "Guardado":(item.number==nil ? "Guardar en historial":"Guardar equipo"),systemImage:item.saved ? "star.fill":"star")
                    }
                    if item.saved,model.screen == .watching {Button("Guardar miniatura…"){savePreview(item.id)}}
                    Spacer()
                    if item.number==nil {Text("Código de un solo uso").font(.callout).foregroundStyle(.secondary)}
                }
            }
            screen
            if model.allowFiles || files.busy || files.lastSaved != nil {transfers}
            else if model.control || model.requested {
                Guidance(text:"Para enviar o aceptar archivos, retira primero el control remoto.")
            }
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
                            Guidance(text:"Elige un monitor y decide si das control.")
                        }
                        Spacer()
                        Button(showShare ? "Ocultar opciones":"Compartir pantalla…"){
                            showShare.toggle();if showShare {refresh()}
                        }.disabled(files.busy).controlSize(.large)
                    }
                    if showShare {
                        Divider()
                        if !permissions.screenOK {guide(true)}
                        else {
                            Button("Solo imagen · Elegir pantalla…"){model.share(control:false)}
                                .buttonStyle(KiwyAction()).disabled(files.busy)
                            if !permissions.accessOK {guide(false)}
                            else {
                                Button("Imagen y control · Elegir pantalla…"){model.share(control:true)}
                                    .controlSize(.large).disabled(files.busy)
                                Guidance(text:"El otro equipo podrá usar tu mouse y teclado y modificar archivos. Cierra datos privados. Retira el control con Control + Mayús + F8 o desde la barra de menús.")
                            }
                        }
                    }
                    if files.busy {Guidance(text:"Termina la transferencia antes de compartir pantalla.")}
                }.card()
            } else {
                HStack {
                    RoleIcon(symbol:"display")
                    Guidance(text:"Para ver la pantalla del otro equipo, pídele que elija Compartir pantalla. También puedes enviar archivos.")
                }.card()
            }
        case .creating,.joining:
            HStack {ProgressView().controlSize(.small);Text("Conectando la pantalla…");Spacer();revoke}.card()
        case .sharing:
            HStack {
                RoleIcon(symbol:"rectangle.on.rectangle")
                VStack(alignment:.leading,spacing:5) {
                    SectionCaption(model.control ? "El otro equipo controla esta Mac":"Compartiendo la pantalla")
                    Guidance(text:model.requested || model.control ? "Retira el control desde la barra de menús o con Control + Mayús + F8.":"Solo imagen. Para dejar de compartir, termina la sesión.")
                }
                Spacer();revoke
            }.card()
        case .offered:
            VStack(alignment:.leading,spacing:12) {
                SectionCaption("El otro equipo ofrece su pantalla")
                Guidance(text:model.requested ? "Permitirá usar el teclado y mouse en esta sesión. Para salir del control, pulsa "+releaseKey+".":"La sesión es de solo imagen.")
                if files.busy {Guidance(text:"Finaliza o cancela la transferencia para continuar.")}
                Button(model.requested ? "Aceptar pantalla y control":"Ver pantalla"){model.viewScreen()}
                    .buttonStyle(KiwyAction()).disabled(files.busy)
            }.card()
        case .watching:
            VStack(alignment:.leading,spacing:9) {
                DirectCanvas(view:model.media.view).aspectRatio(660.0/380.0,contentMode:.fit).frame(maxWidth:.infinity)
                    .accessibilityLabel("Pantalla del equipo verificado")
                HStack {
                    Guidance(text:model.control ? "Haz clic en la imagen para controlar. Pulsa "+releaseKey+" para volver.":"Solo imagen.")
                    Spacer();revoke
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
                Button(files.preparing ? "Preparando…":"Enviar archivo…",action:send)
                    .buttonStyle(KiwyAction()).disabled(!model.allowFiles || files.preparing || files.outgoing != nil)
            }
            if let file=files.incoming {
                Divider()
                Text("Te envían "+file.label).font(.headline).textSelection(.enabled)
                if let url=files.destination {
                    Text(url.path).font(.callout).textSelection(.enabled)
                    progress(file,completed:files.received)
                } else {
                    HStack {
                        Button("Aceptar y guardar…"){accept(file)}.buttonStyle(KiwyAction()).disabled(!model.allowFiles)
                        Button("Rechazar",role:.destructive){files.cancel(file.id)}
                    }
                }
            }
            if let file=files.outgoing {
                Divider()
                Text("Enviando "+file.label).font(.headline)
                if !files.accepted {Guidance(text:"Esperando que lo acepten…")}
                progress(file,completed:files.sent)
            }
            if !files.notice.isEmpty {Guidance(text:files.notice)}
            if let url=files.lastSaved {
                Text(url.path).textSelection(.enabled).font(.callout)
                Button("Mostrar en Finder"){NSWorkspace.shared.activateFileViewerSelecting([url])}.disabled(!model.allowFiles)
            }
        }.card()
    }
    private func progress(_ file:DirectFile,completed:Int)->some View {
        HStack {
            ProgressView(value:Double(completed),total:Double(file.size)).accessibilityLabel("Transferencia de "+file.name)
            Text(String(completed*100/file.size)+" %").monospacedDigit()
            Button("Cancelar"){files.cancel(file.id)}
        }
    }
}
