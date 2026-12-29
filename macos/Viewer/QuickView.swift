import SwiftUI
import AppKit

struct QuickView:View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model:QuickSession
    @ObservedObject private var history:DirectHistory
    private final class Options:ObservableObject {
        @Published var showShare=false
        @Published var copied=false
    }
    @StateObject private var options=Options()
    let permission:(String)->Void

    @MainActor init(permission:@escaping(String)->Void) {
        let book=DirectHistory.shared
        history=book
        _model=StateObject(wrappedValue:QuickSession(history:book))
        self.permission=permission
    }
    private func close(){model.stop();dismiss()}
    private func saveSettings(){
        UserDefaults.standard.set(model.activeOrigin,forKey:"KiwyQuickOrigin")
        UserDefaults.standard.set(model.name,forKey:"KiwyQuickName")
    }
    private func forgetNumber(){
        let prompt=NSAlert()
        prompt.messageText="¿Olvidar el número de esta Mac?"
        prompt.informativeText="Se eliminará la identidad de "+model.origin+" del llavero. Para que vuelvan a llamarte tendrás que compartir el nuevo número."
        prompt.addButton(withTitle:"Cancelar");prompt.addButton(withTitle:"Olvidar número")
        if prompt.runModal() == .alertSecondButtonReturn {model.forgetNumber()}
    }
    private func copyID(){
        let clipboard=NSPasteboard.general
        clipboard.clearContents();options.copied=clipboard.setString(model.number,forType:.string)
    }
    private var panelHeight:CGFloat {
        switch model.stage {
        case .live:return 630
        case .listening:return history.entries.isEmpty ? 505:638
        case .ring,.calling,.negotiating,.accepting:return 440
        case .idle:return history.entries.isEmpty ? 515:610
        case .connecting:return 420
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:0) {
            HStack(spacing:12){
                RoleIcon(symbol:"number")
                VStack(alignment:.leading,spacing:3) {
                    Text("Por código").font(.system(size:23,weight:.bold,design:.rounded)).accessibilityAddTraits(.isHeader)
                    Text(subtitle).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                if model.stage == .live {
                    Button("Desconectar",role:.destructive){model.stop()}.controlSize(.large)
                } else {
                    Button("Cerrar",action:close).controlSize(.large)
                }
            }.padding(.horizontal,22).padding(.vertical,15)
            Divider()
            ScrollView {
                VStack(alignment:.leading,spacing:15) {
                    if !model.notice.isEmpty {Notice(message:model.notice)}
                    if !history.error.isEmpty {Notice(message:history.error)}
                    switch model.stage {
                    case .idle:entry
                    case .connecting:waiting("Conectando al servidor…")
                    case .listening:lobby
                    case .calling,.accepting,.negotiating,.ring:request
                    case .live:
                        QuickReady(model:model,direct:model.direct,files:model.direct.files,permission:permission,
                                   showShare:$options.showShare,history:history,recordID:model.recordID)
                    }
                    if model.stage == .idle || model.stage == .listening {
                        QuickContacts(model:model,history:history)
                    }
                }.frame(maxWidth:.infinity,alignment:.leading).padding(22)
            }.id(model.stage)
        }.frame(width:714,height:panelHeight)
        .background(KiwyStyle.surface).tint(KiwyStyle.tint)
        .interactiveDismissDisabled(model.stage != .idle)
        .onAppear{
            if model.origin.isEmpty {model.origin=UserDefaults.standard.string(forKey:"KiwyQuickOrigin") ?? QuickIdentity.defaultOrigin}
            model.name=UserDefaults.standard.string(forKey:"KiwyQuickName") ?? ComputerName.local
        }
        .onChange(of:model.stage){stage in
            if stage == .listening {saveSettings()}
            if stage == .idle {options.copied=false;options.showShare=false}
            if stage == .live,model.automatic,let peer=model.peer {
                NSAccessibility.post(element:NSApp as Any,notification:.announcementRequested,
                    userInfo:[.announcement:"Conexión automática con "+peer.id.map(String.init).joined(separator:" ")+". Tu pantalla sigue privada.",.priority:NSAccessibilityPriorityLevel.high.rawValue])
            }
            if stage == .ring,let peer=model.peer {
                NSAccessibility.post(element:NSApp as Any,notification:.announcementRequested,
                     userInfo:[.announcement:"Solicitud de "+peer.name+", número "+peer.id.map(String.init).joined(separator:" "),.priority:NSAccessibilityPriorityLevel.high.rawValue])
            }
        }
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didHideNotification)){_ in
            if model.stage != .live {model.stop("Se pausaron las solicitudes al ocultar Kiwy.")}
        }
        .onDisappear{model.stop()}
    }
    private var subtitle:String {
        if model.stage == .live,let peer=model.peer {
            return (model.automatic ? "Conexión automática  ·  ":"Sesión cifrada  ·  ")+DirectContact.display(peer.id)
        }
        if !model.activeOrigin.isEmpty {return model.activeOrigin}
        return "Conecta dos equipos con un solo número"
    }
    private var entry:some View {
        VStack(alignment:.leading,spacing:13) {
            SectionCaption("Activa el número de esta Mac")
            Guidance(text:"Usa el mismo servidor en ambos equipos. Solo recibes solicitudes aquí. Puedes activar la aceptación automática para equipos guardados de confianza.")
            VStack(alignment:.leading,spacing:5) {
                Text("Servidor de confianza").font(.headline)
                TextField("https://…",text:$model.origin).accessibilityLabel("Servidor HTTPS de confianza")
                Text("Nombre visible para la otra persona").font(.headline).padding(.top,4)
                TextField("Mi Mac",text:$model.name)
            }.textFieldStyle(.roundedBorder).controlSize(.large)
            Guidance(text:model.origin.isEmpty ?
                "No hay servidor configurado. Pide su dirección a quien lo administra o usa Directo por QR desde Inicio sin configurar un servidor." :
                "Al activar, Kiwy guarda en el llavero una identidad exclusiva de este servidor. El servidor conoce tu número, nombre y datos de conexión. Cloudflare recibe tu IP para encontrar la ruta directa.")
            HStack {
                Button("Activar mi número"){model.enable()}.buttonStyle(KiwyAction()).disabled(model.origin.isEmpty || model.name.isEmpty)
                Spacer()
                Button("Olvidar mi número…",action:forgetNumber).disabled(QuickIdentity.origin(model.origin)==nil)
            }
        }.card()
    }
    private var lobby:some View {
        VStack(alignment:.leading,spacing:15){
            HStack(spacing:14) {
                VStack(alignment:.leading,spacing:7){
                    Text("Tu número en esta Mac").font(.headline)
                    Text(DirectContact.display(model.number)).font(.system(size:27,weight:.bold,design:.monospaced))
                        .foregroundStyle(KiwyStyle.onDark).textSelection(.enabled)
                        .accessibilityLabel(model.number.map(String.init).joined(separator:" "))
                }
                Spacer()
                Button(options.copied ? "Copiado":"Copiar número",action:copyID)
                    .buttonStyle(.plain).font(.headline).padding(.horizontal,14).frame(height:36)
                    .foregroundStyle(.black).background(KiwyStyle.onDark,in:RoundedRectangle(cornerRadius:10))
            }.padding(18).foregroundStyle(.white).background(KiwyStyle.ink,in:RoundedRectangle(cornerRadius:15))
            HStack {
                Label("Esperando solicitudes",systemImage:"antenna.radiowaves.left.and.right")
                    .font(.callout).foregroundStyle(KiwyStyle.tint)
                Spacer()
                Button("Desactivar"){model.stop()}
            }
            VStack(alignment:.leading,spacing:10) {
                SectionCaption("Conectar a otro equipo")
                HStack {
                    TextField("Número de 12 dígitos",text:$model.dial).textFieldStyle(.roundedBorder)
                        .font(.system(size:16,design:.monospaced)).controlSize(.large).onSubmit{model.call()}
                    Button("Solicitar conexión"){model.call()}.buttonStyle(KiwyAction())
                        .disabled(DirectContact.number(model.dial)==nil)
                }
                Guidance(text:"La otra persona decide si acepta automáticamente a esta Mac. Pantalla, control y archivos requieren permisos separados.")
            }.card()
        }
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
                    Guidance(text:"Confirma el número con la otra persona. Aceptar solo establece una conexión cifrada. Tu pantalla sigue privada y conservas el control de esta Mac.")
                    HStack {
                        Button("Aceptar conexión"){model.accept()}.buttonStyle(KiwyAction())
                        Button("Rechazar",role:.destructive){model.reject()}.controlSize(.large)
                    }
                }
            }.card()
        }
        if model.stage != .ring {
            waiting(model.automatic ? "Aceptada automáticamente. Preparando la conexión…":
                     model.stage == .calling ? "Esperando que acepten…":"Preparando la conexión cifrada…")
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

private struct QuickContacts:View {
    @ObservedObject var model:QuickSession
    @ObservedObject var history:DirectHistory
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
    private func forget(_ entry:DirectContact?=nil){
        let alert=NSAlert()
        alert.messageText=entry==nil ? "¿Borrar las conexiones recientes?":"¿Olvidar este equipo?"
        alert.informativeText=entry==nil ? "Se conservan los equipos guardados.":"Se eliminarán el historial, alias, identidad recordada y miniatura de esta Mac."
        alert.addButton(withTitle:"Cancelar");alert.addButton(withTitle:"Eliminar")
        guard alert.runModal() == .alertSecondButtonReturn else{return}
        if let entry {history.forget(entry.id)} else {history.clearRecent()}
    }
    var body:some View {
        if !history.entries.isEmpty {
            VStack(alignment:.leading,spacing:12) {
                HStack {
                    SectionCaption("Equipos guardados y recientes")
                    Spacer();Button("Borrar recientes…"){forget()}
                }
                Guidance(text:"Guardar un equipo no le da acceso. Activa la confianza solo para equipos que reconoces.")
                ForEach(history.entries.sorted{$0.saved && !$1.saved}) {entry in
                    Divider()
                    HStack(spacing:11) {
                        if let data=entry.preview,let image=NSImage(data:data) {
                            Image(nsImage:image).resizable().scaledToFit().frame(width:70,height:48).accessibilityLabel("Miniatura de "+entry.name)
                        } else {RoleIcon(symbol:entry.platform=="android" ? "iphone":"display")}
                        VStack(alignment:.leading,spacing:3){
                            Text(entry.name).font(.headline)
                            if let number=entry.number,let origin=entry.origin {
                                Text(DirectContact.display(number)+"  ·  "+origin).font(.callout).textSelection(.enabled)
                            } else {Text("Directo por QR · Sin número reutilizable").font(.callout)}
                            if let date=entry.lastSeen {Text(date.formatted(date:.abbreviated,time:.shortened)).font(.caption).foregroundStyle(.secondary)}
                        }
                        Spacer()
                        if entry.saved,entry.number != nil {
                            Button("Reconectar"){model.reconnect(entry)}
                                .accessibilityLabel("Reconectar a "+entry.name)
                        } else if !entry.saved {
                            Button("Guardar"){history.setSaved(entry.id,true)}.accessibilityLabel("Guardar "+entry.name)
                        }
                        Menu {
                            Button("Cambiar alias…"){rename(entry)}
                            if entry.preview != nil {Button("Quitar miniatura"){history.preview(entry.id,nil)}}
                            if entry.saved {Button("Quitar de guardados"){history.setSaved(entry.id,false)}}
                            Button("Olvidar…",role:.destructive){forget(entry)}
                        } label:{Image(systemName:"ellipsis.circle")}.menuStyle(.borderlessButton).fixedSize()
                            .accessibilityLabel("Opciones de "+entry.name)
                    }
                    if entry.saved,entry.number != nil {
                        QuickTrustSwitch(model:model,entry:entry)
                    }
                }
            }.card()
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
        prompt.informativeText="Equipo de confianza  ·  "+DirectContact.display(binding.remoteNumber)+"\nEsta Mac  ·  "+DirectContact.display(binding.localNumber)+"\nServidor  ·  "+binding.origin+"\n\nMientras estés escuchando en Por código, ese equipo podrá conectarse sin otro aviso. Tendrás que autorizar cada archivo, compartir la pantalla y dar control por separado. Puedes desactivar esta opción en Equipos guardados y recientes."
        prompt.addButton(withTitle:"Cancelar")
        prompt.addButton(withTitle:"Aceptar automáticamente")
        guard prompt.runModal() == .alertSecondButtonReturn,model.canEnableTrust(entry) else{return}
        model.setTrust(entry,enabled:true)
    }
    private var explanation:String? {
        if entry.trusted {return "Equipo de confianza. Solo se acepta la conexión mientras Por código está activo."}
        if !entry.canTrust {return "Confirma primero una sesión con este equipo y el número actual de esta Mac."}
        if model.stage == .live && model.direct.screen != .idle {return "Activa la confianza fuera de la pantalla compartida."}
        if !model.canEnableTrust(entry) {return "Para activar la confianza, conecta el número de esta Mac al mismo servidor."}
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
