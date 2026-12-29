import AppKit
import SwiftUI

struct ReceiveFoldersView:View {
    @Environment(\.dismiss) private var dismiss
    private final class Options:ObservableObject {
        @Published var devices:[Device]=[]
        @Published var selection=""
        @Published var feedback=""
        @Published var offline=false
        @Published var revision=0
    }
    @StateObject private var options=Options()
    private let folders=ReceiveFolders.standard
    private var device:Device? { options.devices.first{$0.id==options.selection} }
    private func show(_ error:Error) {options.feedback=error.localizedDescription}
    private func pick(){
        let panel=NSOpenPanel()
        panel.canChooseDirectories=true;panel.canChooseFiles=false;panel.canCreateDirectories=true
        panel.prompt="Usar esta carpeta"
        panel.message="Kiwy guardará aquí los archivos que recibas de "+(device?.name ?? "los equipos sin carpeta propia")+". Elige una carpeta dedicada."
        if panel.runModal() == .OK,let url=panel.url {
            do {
                try folders.choose(url,for:device?.id)
                options.feedback="Carpeta guardada. Los archivos anteriores se quedan donde estaban."
                options.revision+=1
            } catch {show(error)}
        }
    }
    private func open(){
        do {
            let path=try folders.resolve(device?.id)
            if !NSWorkspace.shared.open(path) {throw ReceiveFolders.Issue.unavailable}
        } catch {show(error)}
    }
    var body:some View {
        VStack(alignment:.leading,spacing:16) {
            HStack {
                RoleIcon(symbol:"tray.and.arrow.down.fill")
                Text("Recibir en esta Mac").font(.system(size:22,weight:.bold,design:.rounded)).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Listo"){dismiss()}.keyboardShortcut(.cancelAction)
            }
            Text("Elige dónde guardar los archivos que te envían. Puedes usar una carpeta para todos o asignar una distinta a cada equipo.")
                .fixedSize(horizontal:false,vertical:true)
            Picker("Cuando recibo de",selection:$options.selection){
                Text("Todos los equipos · Predeterminada").tag("")
                ForEach(options.devices){row in Text(row.name+" · "+row.os+" · "+row.ip).tag(row.id)}
            }.onChange(of:options.selection){_ in options.feedback=""}
            VStack(alignment:.leading,spacing:10){
                HStack(spacing:12) {
                    Image(systemName:"folder.fill").font(.system(size:32)).foregroundStyle(KiwyStyle.tint).accessibilityHidden(true)
                    VStack(alignment:.leading,spacing:4){
                        Text(folders.customized(device?.id) ? "Carpeta personalizada" : device == nil ? "Descargas" : "Usa la predeterminada").font(.headline)
                        Text(folders.display(device?.id)).textSelection(.enabled).font(.callout).fixedSize(horizontal:false,vertical:true)
                    }.id(options.revision)
                }
                HStack {
                    Button("Abrir en Finder",action:open).buttonStyle(KiwyAction())
                    Button("Cambiar…",action:pick)
                    if folders.customized(device?.id) {
                        Button(device == nil ? "Usar Descargas":"Usar predeterminada"){
                            folders.reset(device?.id);options.revision+=1
                            options.feedback="Se usará la nueva ubicación en la próxima transferencia."
                        }
                    }
                }
            }.padding(16).frame(maxWidth:.infinity,alignment:.leading)
                .background(KiwyStyle.tint.opacity(0.07),in:RoundedRectangle(cornerRadius:14))
            if !options.feedback.isEmpty {Text(options.feedback).fixedSize(horizontal:false,vertical:true).accessibilityLabel("Estado. "+options.feedback)}
            if options.offline {Text("Para ver los equipos, conecta Tailscale, inicia sesión en Kiwy en esta Mac y vuelve a abrir Archivos recibidos.").foregroundStyle(.secondary)}
            Divider()
            Text("Cómo traer un archivo del otro equipo").font(.headline)
            Text("1. En el otro equipo, selecciona el archivo en Finder o el Explorador y cópialo.\n2. En tu sesión en la Mac, elige Archivos → Recibir archivo copiado.\n3. Revisa la ubicación, pulsa Guardar y usa Mostrar en Finder para encontrarlo.")
                .fixedSize(horizontal:false,vertical:true).lineSpacing(3)
            Text("Los envíos directos llegan a la carpeta elegida. Las ubicaciones explícitas al arrastrar archivos se respetan. La asistencia sin VPN no incluye transferencias.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
        }.padding(24).frame(width:570,alignment:.leading)
        .task {
            let api=PrivateEndpoint(PrivateEndpoint.local)
            let login:Login?=try? await api.request("kiwy/me")
            options.devices=(login?.devices ?? []).filter{$0.mine && !$0.host}
            options.offline=login?.authenticated != true
        }
    }
}
