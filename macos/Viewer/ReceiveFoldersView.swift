import AppKit
import SwiftUI

struct ReceiveFoldersView:View {
    var embedded=false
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
            if !embedded {
                HStack {
                    RoleIcon(symbol:"tray.and.arrow.down.fill")
                    Text("Archivos recibidos").font(.system(size:22,weight:.bold,design:.rounded)).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button("Listo"){dismiss()}.keyboardShortcut(.cancelAction)
                }
            }
            VStack(alignment:.leading,spacing:8) {
                SectionCaption("Guardar archivos")
                Guidance(text:"Por código o QR, Guardado rápido usa la carpeta predeterminada. Guardar como… te deja elegir otra ubicación para ese envío.")
            }.card()
            VStack(alignment:.leading,spacing:12) {
                SectionCaption("Carpeta de recepción")
                Guidance(text:"Elige Todos para cambiar la carpeta de Guardado rápido. Las excepciones por equipo solo se aplican a Tailscale.")
                folderSelection
                if options.offline {
                    Guidance(text:"Puedes usar la carpeta predeterminada sin Tailscale.")
                }
                DisclosureGroup("Cómo recibir un archivo copiado") {
                    VStack(alignment:.leading,spacing:6) {
                        StepLine(1,"Copia el archivo en Finder o el Explorador del otro equipo.")
                        StepLine(2,"En la sesión de esta Mac, elige Archivos → Recibir archivo copiado.")
                        StepLine(3,"Revisa la ubicación y pulsa Guardar. Usa Mostrar en Finder para encontrarlo.")
                    }.frame(maxWidth:.infinity,alignment:.leading).padding(.top,6)
                }
            }.card()
            Guidance(text:"La asistencia con servidor solo permite compartir la pantalla y el control.")
        }.padding(embedded ? 0:24).frame(width:embedded ? nil:570,alignment:.leading)
        .task {
            let api=PrivateEndpoint(PrivateEndpoint.local)
            let login:Login?=try? await api.request("kiwy/me")
            options.devices=(login?.devices ?? []).filter{$0.mine && !$0.host}
            options.offline=login?.authenticated != true
        }
    }
    @ViewBuilder private var folderSelection:some View {
        Picker("Equipo",selection:$options.selection){
            Text("Todos · Carpeta predeterminada").tag("")
            ForEach(options.devices){row in Text(row.name+" · "+row.os+" · "+row.ip).lineLimit(1).truncationMode(.middle).tag(row.id)}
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
                Button("Cambiar carpeta…",action:pick)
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
    }
}
