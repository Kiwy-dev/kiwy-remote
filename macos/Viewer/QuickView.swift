import AppKit
import SwiftUI

/// The window owns the connection so changing a sidebar page doesn't tear it down.
struct QuickView:View {
    private final class Options:ObservableObject {
        @Published var copied=false
        @Published var showShare=false
    }
    @StateObject private var options=Options()
    @ObservedObject var model:QuickSession
    @ObservedObject var history:DirectHistory
    let permission:(String)->Void
    let contacts,qr,settings:()->Void

    private var displayed:String? {
        model.number.isEmpty ? model.previewNumber:model.number
    }
    private func copyID(){
        guard model.stage == .listening else{return}
        let clipboard=NSPasteboard.general
        clipboard.clearContents();options.copied=clipboard.setString(model.number,forType:.string)
    }
    var body:some View {
        if !model.notice.isEmpty {Notice(message:model.notice)}
        if !history.error.isEmpty {Notice(message:history.error)}
        switch model.stage {
        case .idle,.listening:
            HStack {
                Text("Conexión remota").font(.system(size:26,weight:.bold,design:.rounded)).accessibilityAddTraits(.isHeader)
                Spacer()
                Button(action:qr){Label("Usar QR",systemImage:"qrcode")}
                    .controlSize(.large)
                    .help("Crea o abre una invitación. Se pausarán las solicitudes por código.")
            }
            codeCard
            dialer
            QuickContacts(model:model,history:history,compact:true,showAll:contacts)
        case .connecting:waiting("Activando el código de esta Mac…")
        case .calling,.accepting,.negotiating,.ring:request
        case .live:
            HStack {
                VStack(alignment:.leading,spacing:4) {
                    let alias=history.entries.first(where:{$0.id==model.recordID})?.name
                    Text(alias ?? model.peer?.name ?? "Sesión activa")
                        .font(.system(size:22,weight:.bold,design:.rounded)).accessibilityAddTraits(.isHeader)
                    if let peer=model.peer {
                        Label("Sesión cifrada  ·  "+DirectContact.display(peer.id),systemImage:"lock")
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button("Desconectar",role:.destructive){model.endSession()}.controlSize(.large)
            }
            QuickReady(model:model,direct:model.direct,files:model.direct.files,permission:permission,
                       showShare:$options.showShare,history:history,recordID:model.recordID)
        }
    }
    private var codeCard:some View {
        HStack(spacing:12){
            VStack(alignment:.leading,spacing:7){
                HStack {
                    Text("Código de esta Mac").font(.headline)
                    if model.stage == .listening {
                        Label("Activo",systemImage:"checkmark.circle.fill").font(.callout).foregroundStyle(KiwyStyle.onDark)
                    }
                }
                if let value=displayed {
                    Text(DirectContact.display(value)).font(.system(size:26,weight:.bold,design:.monospaced))
                        .foregroundStyle(model.stage == .listening ? KiwyStyle.onDark:Color.white.opacity(0.8))
                        .textSelection(.enabled).lineLimit(1).minimumScaleFactor(0.8)
                        .accessibilityLabel(value.map(String.init).joined(separator:" "))
                }
                Text(model.stage == .listening
                     ? (model.background ? "Disponible también en segundo plano. Tu pantalla sigue privada." : "Dáselo a quien quieras invitar. Tu pantalla sigue privada.")
                     : (model.background ? "Solicitudes en pausa. Reintenta para volver a recibirlas." : "Actívalo para recibir solicitudes."))
                    .font(.callout).foregroundStyle(.white.opacity(0.82)).fixedSize(horizontal:false,vertical:true)
            }
            Spacer(minLength:4)
            if model.stage == .listening {
                Button(action:copyID){Label(options.copied ? "Copiado":"Copiar",systemImage:options.copied ? "checkmark":"doc.on.doc")}
                    .buttonStyle(CodeButton()).accessibilityLabel("Copiar código de esta Mac")
                Button {model.setBackground(false)} label:{Image(systemName:"pause.circle").font(.title2).frame(width:32,height:36)}
                    .buttonStyle(.plain).help("Dejar de recibir solicitudes").accessibilityLabel("Desactivar código")
            } else {
                Button(model.background ? "Reintentar":"Activar código"){model.enable()}.buttonStyle(CodeButton())
            }
        }.padding(20).frame(maxWidth:.infinity,alignment:.leading)
            .foregroundStyle(.white).background(KiwyStyle.ink,in:RoundedRectangle(cornerRadius:15))
    }
    private var dialer:some View {
        VStack(alignment:.leading,spacing:11) {
            SectionCaption("Conectar a otro equipo")
            HStack(spacing:10) {
                TextField("Código de 12 dígitos",text:$model.dial)
                    .font(.system(size:16,design:.monospaced)).textFieldStyle(.roundedBorder).controlSize(.large)
                    .accessibilityLabel("Código del otro equipo, 12 dígitos")
                    .onSubmit{if DirectContact.number(model.dial) != nil {model.connect()}}
                Button("Conectar"){model.connect()}.buttonStyle(KiwyAction())
                    .disabled(DirectContact.number(model.dial)==nil)
            }
            if !model.dial.isEmpty && DirectContact.number(model.dial)==nil {
                Text("Escribe 12 dígitos. Puedes pegar el código con espacios o guiones.").font(.callout).foregroundStyle(.secondary)
            }
            if model.stage == .idle {
                let server=model.origin==QuickIdentity.defaultOrigin ? "Kiwy":model.origin
                HStack(alignment:.firstTextBaseline) {
                    Text("Al activar o conectar, "+server+" recibe tu nombre, código e IP.").fixedSize(horizontal:false,vertical:true)
                    Button("Ajustes",action:settings).buttonStyle(.plain).foregroundStyle(KiwyStyle.tint).underline()
                }.font(.callout).foregroundStyle(.secondary)
            } else if model.activeOrigin != QuickIdentity.defaultOrigin {
                Text("Servidor personalizado · "+model.activeOrigin).font(.callout).foregroundStyle(.secondary)
            }
        }.card()
    }
    private func waiting(_ message:String)->some View {
        HStack(spacing:14) {ProgressView().controlSize(.small);Text(message);Spacer();Button("Cancelar"){model.cancel()}}.card()
    }
    @ViewBuilder private var request:some View {
        if let peer=model.peer {
            VStack(alignment:.leading,spacing:15) {
                SectionCaption(model.stage == .ring ? "Alguien solicita conectarse":"Solicitud de conexión")
                if let known=history.contact(model.activeOrigin,peer.id),known.saved {
                    Label("Equipo guardado · "+known.name,systemImage:"star.fill").foregroundStyle(KiwyStyle.tint)
                }
                Text(DirectContact.display(peer.id)).font(.system(size:26,weight:.semibold,design:.monospaced))
                    .accessibilityLabel(peer.id.map(String.init).joined(separator:" "))
                Text("Nombre indicado por el equipo  ·  "+peer.name+"  ·  "+(peer.platform=="macos" ? "macOS":peer.platform.capitalized))
                if model.stage == .ring {
                    Guidance(text:"Confirma el número con la otra persona. Aceptar solo establece una conexión cifrada. Tu pantalla sigue privada.")
                    HStack {
                        Button("Aceptar conexión"){model.accept()}.buttonStyle(KiwyAction())
                        Button("Rechazar",role:.destructive){model.reject()}.controlSize(.large)
                    }
                }
            }.card()
        }
        if model.stage != .ring {
            let step = model.stage == .calling ? "Esperando que acepten…" :
                (model.stage == .accepting ? "Confirmando la solicitud…" : model.progress)
            waiting((model.automatic ? "Aceptada automáticamente. " : "") + step)
        }
    }
}

private struct QuickReady:View {
    @ObservedObject var model:QuickSession
    @ObservedObject var direct:DirectSession
    @ObservedObject var files:DirectFiles
    let permission:(String)->Void
    @Binding var showShare:Bool
    @ObservedObject var history:DirectHistory
    let recordID:UUID?
    var body:some View {
        if model.automatic && direct.screen == .idle {
            Label("Conexión aceptada automáticamente. Tu pantalla sigue privada.",systemImage:"checkmark.shield")
                .font(.callout).foregroundStyle(KiwyStyle.tint)
        }
        if let item=history.entries.first(where:{$0.id==recordID}),item.saved {
            QuickTrustSwitch(model:model,entry:item)
        }
        if !direct.notice.isEmpty {Notice(message:direct.notice)}
        DirectReady(model:direct,files:files,permission:permission,showShare:$showShare,history:history,recordID:recordID)
    }
}

struct QuickContacts:View {
    private final class Options:ObservableObject {
        @Published var search=""
        @Published var filter=0
        @Published var editingAccess:UUID?
    }
    @StateObject private var options=Options()
    @ObservedObject var model:QuickSession
    @ObservedObject var history:DirectHistory
    let compact:Bool
    let showAll:()->Void
    private var matches:[DirectContact] {
        let term=options.search.trimmingCharacters(in:.whitespacesAndNewlines)
        let digits=term.filter(\.isNumber)
        return history.entries.filter { entry in
            if !compact {
                if options.filter==1 && !entry.saved {return false}
                if options.filter==2 && !entry.trusted {return false}
                if !term.isEmpty {
                    let text=[entry.name,entry.label ?? "",entry.platform ?? ""].joined(separator:" ")
                    let byNumber = !digits.isEmpty && term.allSatisfy{$0.isNumber || $0==" " || $0=="-"} && entry.number?.contains(digits)==true
                    if !byNumber && !text.localizedStandardContains(term) {return false}
                }
            }
            return true
        }.sorted { ($0.pinned==true) && ($1.pinned != true) }
    }
    private func rename(_ entry:DirectContact){
        let alert=NSAlert()
        alert.messageText="Alias en esta Mac"
        let field=NSTextField(string:entry.alias)
        field.placeholderString=entry.label ?? "Nombre para recordar el equipo"
        field.frame.size=NSSize(width:320,height:26)
        field.setAccessibilityLabel("Alias personalizado")
        alert.accessoryView=field;alert.window.initialFirstResponder=field
        alert.addButton(withTitle:"Guardar");alert.addButton(withTitle:"Cancelar")
        if alert.runModal() == .alertFirstButtonReturn {history.renameAlias(entry.id,field.stringValue)}
    }
    private func removeSaved(_ entry:DirectContact){
        if entry.trusted || entry.preview != nil {
            let alert=NSAlert()
            alert.messageText="¿Quitar de guardados a "+entry.name+"?"
            alert.informativeText="El equipo permanecerá en recientes. Se quitarán su miniatura y el permiso de conexión automática."
            alert.addButton(withTitle:"Cancelar");alert.addButton(withTitle:"Quitar")
            guard alert.runModal() == .alertSecondButtonReturn else{return}
        }
        history.setSaved(entry.id,false)
    }
    private func forget(_ entry:DirectContact?=nil){
        let alert=NSAlert()
        alert.messageText=entry==nil ? "¿Borrar las conexiones recientes?":"¿Olvidar este equipo?"
        alert.informativeText=entry==nil ? "Se conservan los equipos guardados.":"Se eliminarán el historial, alias, identidad recordada y miniatura de esta Mac."
        alert.addButton(withTitle:"Cancelar");alert.addButton(withTitle:"Eliminar")
        guard alert.runModal() == .alertSecondButtonReturn else{return}
        if let entry {history.forget(entry.id)} else {history.clearRecent()}
    }
    var body:some View {
        let rows=matches
        if !compact {
            HStack {
                Text("Equipos").font(.system(size:26,weight:.bold,design:.rounded)).accessibilityAddTraits(.isHeader)
                Spacer()
                if history.entries.contains(where:{!$0.saved}) {Button("Borrar recientes…"){forget()}}
            }
            TextField("Buscar por nombre, apodo o código",text:$options.search)
                .accessibilityLabel("Buscar equipos").textFieldStyle(.roundedBorder).controlSize(.large)
            Picker("Mostrar",selection:$options.filter){
                Text("Todos").tag(0)
                Text("Guardados").tag(1)
                Text("De confianza").tag(2)
            }.pickerStyle(.segmented).labelsHidden()
            if !model.notice.isEmpty {Notice(message:model.notice)}
            if !history.error.isEmpty {Notice(message:history.error)}
        } else {
            HStack {
                SectionCaption("Recientes")
                Spacer()
                if !rows.isEmpty {Button("Ver todos",action:showAll).buttonStyle(.plain).foregroundStyle(KiwyStyle.tint).underline()}
            }
        }
        if rows.isEmpty {
            HStack(spacing:12) {
                RoleIcon(symbol:history.entries.isEmpty ? "laptopcomputer.and.iphone":"magnifyingglass")
                if history.entries.isEmpty {
                    Guidance(text:"Tus equipos aparecerán aquí después de la primera conexión.")
                } else {Guidance(text:"No hay equipos con ese filtro.")}
            }.card()
        } else {
            VStack(alignment:.leading,spacing:13) {
                ForEach(Array(rows.prefix(compact ? 4:rows.count))) {entry in
                    if entry.id != rows.first?.id {Divider()}
                    contact(entry)
                }
            }.card()
        }
    }
    @ViewBuilder private func contact(_ entry:DirectContact)->some View {
        HStack(spacing:10) {
            if let data=entry.preview,let image=NSImage(data:data) {
                Image(nsImage:image).resizable().scaledToFit().frame(width:66,height:45)
                    .accessibilityLabel("Miniatura de "+entry.name)
            } else {RoleIcon(symbol:entry.platform=="android" ? "iphone":"display")}
            VStack(alignment:.leading,spacing:4){
                HStack(spacing:5) {
                    if entry.pinned==true {Image(systemName:"pin.fill").foregroundStyle(KiwyStyle.tint).accessibilityLabel("Fijado")}
                    Text(entry.name).font(.headline).lineLimit(1).truncationMode(.middle)
                    if entry.trusted {Image(systemName:"checkmark.shield.fill").foregroundStyle(KiwyStyle.tint).accessibilityLabel("De confianza")}
                }
                if let label=entry.label,entry.name != label {Text(label).font(.callout).lineLimit(1)}
                HStack(spacing:5) {
                    Text(entry.number.map(DirectContact.display) ?? "Invitación QR").textSelection(.enabled)
                    if let date=entry.lastSeen {Text("·");Text("Hace \(date,style:.relative)").help(date.formatted())}
                }.font(.callout).foregroundStyle(.secondary)
                if let origin=entry.origin,origin != QuickIdentity.defaultOrigin {
                    Text(origin).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                }
            }
            Spacer(minLength:2)
            if entry.number != nil {
                Button("Conectar"){
                    if entry.saved {model.reconnect(entry)}
                    else if let origin=entry.origin,let number=entry.number {
                        if model.stage == .listening && model.activeOrigin != origin {
                            model.notice="Desactiva el código antes de cambiar de servidor."
                        } else {
                            model.origin=origin;model.dial=number;model.connect()
                        }
                    }
                }.accessibilityLabel("Conectar a "+entry.name)
            }
            if !entry.saved {
                Button {history.setSaved(entry.id,true)} label:{Image(systemName:"star").frame(width:23,height:25)}
                    .buttonStyle(.plain).accessibilityLabel("Guardar "+entry.name).help("Guardar equipo")
            } else {
                Button {removeSaved(entry)} label:{Image(systemName:"star.fill").foregroundStyle(KiwyStyle.tint).frame(width:23,height:25)}
                    .buttonStyle(.plain).accessibilityLabel("Quitar de guardados a "+entry.name).help("Quitar de guardados")
            }
            Menu {
                Button("Cambiar apodo…"){rename(entry)}
                if entry.saved {
                    Button(entry.pinned==true ? "Desfijar":"Fijar al principio"){history.pin(entry.id,entry.pinned != true)}
                    if entry.number != nil {
                        Button(options.editingAccess==entry.id ? "Ocultar acceso":"Acceso de confianza…"){options.editingAccess=options.editingAccess==entry.id ? nil:entry.id}
                    }
                    if entry.preview != nil {Button("Quitar miniatura"){history.preview(entry.id,nil)}}
                    Button("Quitar de guardados"){removeSaved(entry)}
                } else {Button("Guardar equipo"){history.setSaved(entry.id,true)}}
                Divider()
                Button("Olvidar…",role:.destructive){forget(entry)}
            } label:{Image(systemName:"ellipsis.circle").font(.title3)}
                .menuStyle(.borderlessButton).fixedSize().accessibilityLabel("Opciones de "+entry.name)
        }
        if entry.saved,entry.number != nil,options.editingAccess==entry.id {
            QuickTrustSwitch(model:model,entry:entry)
        }
    }
}

private struct CodeButton:ButtonStyle {
    func makeBody(configuration:Configuration)->some View {
        configuration.label.font(.headline).padding(.horizontal,15).frame(minHeight:36)
            .foregroundStyle(.black).background(KiwyStyle.onDark.opacity(configuration.isPressed ? 0.7:1),in:RoundedRectangle(cornerRadius:10))
    }
}

struct QuickPreferences:View {
    private final class Options:ObservableObject {
        @Published var name=""
        @Published var origin=""
        @Published var saved=false
        @Published var expanded=false
    }
    @StateObject private var options=Options()
    @ObservedObject var model:QuickSession
    let permissions:()->Void
    private var changed:Bool {options.origin != model.origin || options.name != model.name}
    private func forget(){
        let prompt=NSAlert()
        prompt.messageText="¿Olvidar el código de esta Mac?"
        prompt.informativeText="Se borrará la identidad local de "+model.origin+" de esta Mac y se revocará la confianza asociada. Tendrás que compartir el nuevo código."
        prompt.addButton(withTitle:"Cancelar");prompt.addButton(withTitle:"Olvidar código")
        if prompt.runModal() == .alertSecondButtonReturn && model.forgetNumber() {
            UserDefaults.standard.removeObject(forKey:"KiwyQuickLastNumber")
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:12){
            HStack {
                SectionCaption("Esta Mac")
                Spacer()
                Button("Permisos de pantalla y control",action:permissions)
            }
            HStack {
                Text("Nombre visible")
                TextField("Mi Mac",text:$options.name).textFieldStyle(.roundedBorder).disabled(model.stage != .idle)
                    .accessibilityLabel("Nombre que ven los otros equipos")
            }
            Toggle("Recibir solicitudes en segundo plano",isOn:Binding(get:{model.background},set:{model.setBackground($0)}))
                .disabled(changed || (model.stage != .idle && model.stage != .listening))
                .toggleStyle(.switch)
            Guidance(text:"Al abrir Kiwy y al terminar una sesión, se envían tu nombre, código e IP al servidor elegido. Puedes minimizar u ocultar la ventana. Cerrarla pausa las solicitudes. Tu pantalla sigue privada.")
            if model.stage == .listening {
                Button("Desactivar código para editar"){model.setBackground(false)}
            }
            DisclosureGroup("Servidor y privacidad",isExpanded:$options.expanded) {
                VStack(alignment:.leading,spacing:9){
                    Guidance(text:"Kiwy guarda tu identidad cifrada en esta Mac, sin usar el Llavero. El servidor recibe tu nombre, código y datos de conexión. Cloudflare usa tu IP para encontrar una ruta directa.")
                    TextField("Servidor HTTPS de confianza",text:$options.origin).textFieldStyle(.roundedBorder)
                        .accessibilityLabel("Servidor HTTPS de confianza").disabled(model.stage != .idle)
                    HStack {
                        Button("Usar servidor de Kiwy"){options.origin=QuickIdentity.defaultOrigin}.disabled(model.stage != .idle)
                        Spacer()
                        Button("Olvidar mi código…",role:.destructive,action:forget).disabled(model.stage != .idle || changed)
                    }
                }.padding(.top,8)
            }
            if changed {
                let clean=options.name.trimmingCharacters(in:.whitespacesAndNewlines)
                let valid=QuickIdentity.validName(clean) && QuickIdentity.origin(options.origin) != nil
                if !valid {Guidance(text:"Usa un nombre de 1 a 48 caracteres y una dirección HTTPS válida.")}
                Button("Guardar cambios"){
                    guard let url=QuickIdentity.origin(options.origin) else{return}
                    let defaults=UserDefaults.standard
                    if url != model.origin {defaults.removeObject(forKey:"KiwyQuickLastNumber")}
                    if url != model.origin {model.setBackground(false)}
                    model.notice="";model.name=clean;model.origin=url;model.prepareNumber()
                    defaults.set(url,forKey:"KiwyQuickOrigin");defaults.set(clean,forKey:"KiwyQuickName")
                    options.name=clean;options.origin=url;options.saved=model.previewNumber != nil
                }.disabled(!valid || model.stage != .idle)
            } else if options.saved {Text("Cambios guardados").foregroundStyle(KiwyStyle.tint)}
            if model.background && model.stage == .idle {
                Button("Reintentar conexión"){model.enable()}
            }
            if !model.notice.isEmpty {Notice(message:model.notice)}
        }.card().onAppear{
            options.origin=model.origin;options.name=model.name;options.expanded=options.origin != QuickIdentity.defaultOrigin
        }
    }
}

/// An explicit, local, per-device choice. Saving a number, renaming a device
/// and reconnecting never enable this permission.
private struct QuickTrustSwitch:View {
    @ObservedObject var model:QuickSession
    let entry:DirectContact
    private func change(_ enabled:Bool) {
        if !enabled {model.setTrust(entry,enabled:false);return}
        guard model.canEnableTrust(entry),let binding=entry.binding else{return}
        let prompt=NSAlert()
        prompt.messageText="¿Aceptar automáticamente a "+entry.name+"?"
        prompt.informativeText="Equipo de confianza  ·  "+DirectContact.display(binding.remoteNumber)+"\nEsta Mac  ·  "+DirectContact.display(binding.localNumber)+"\nServidor  ·  "+binding.origin+"\n\nMientras tu código esté activo, ese equipo podrá conectarse sin otro aviso. Tendrás que autorizar cada archivo, compartir la pantalla y dar control por separado. Puedes desactivar esta opción en Equipos."
        prompt.addButton(withTitle:"Cancelar")
        prompt.addButton(withTitle:"Aceptar automáticamente")
        guard prompt.runModal() == .alertSecondButtonReturn,model.canEnableTrust(entry) else{return}
        model.setTrust(entry,enabled:true)
    }
    private var explanation:String? {
        if entry.trusted {return "Equipo de confianza. Solo se acepta la conexión mientras tu código está activo."}
        if !entry.canTrust {return "Confirma primero una sesión con este equipo y el número actual de esta Mac."}
        if model.stage == .live && model.direct.screen != .idle {return "Activa la confianza fuera de la pantalla compartida."}
        if !model.canEnableTrust(entry) {return "Activa el código de esta Mac en Inicio con el mismo servidor para poder autorizar al equipo."}
        return nil
    }
    var body:some View {
        VStack(alignment:.leading,spacing:4) {
            HStack(spacing:10) {
                Toggle("Aceptar conexiones automáticamente",isOn:Binding(get:{entry.trusted},set:change))
                    .toggleStyle(.switch).controlSize(.small)
                    .disabled(!entry.trusted && !model.canEnableTrust(entry))
                    .accessibilityLabel("Aceptar conexiones automáticamente de "+entry.name)
                    .accessibilityHint("Solo autoriza la conexión. Pantalla, control y archivos se autorizan por separado.")
                if entry.trusted {
                    Label("Activado",systemImage:"checkmark.shield.fill")
                        .font(.callout.weight(.medium)).foregroundStyle(KiwyStyle.tint).accessibilityHidden(true)
                }
            }
            if let explanation {Text(explanation).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)}
        }
    }
}
