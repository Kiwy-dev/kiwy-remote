import SwiftUI

struct AccessGuide:View {
    @ObservedObject var store:Directory
    let permission:(String)->Void
    let folders:()->Void
    let settings:()->Void
    private final class Options:ObservableObject {
        @Published var expanded:String?
        @Published var requested=Set<String>()
    }
    @StateObject private var options=Options()

    var body:some View {
        PageHeading("Permisos de esta Mac","Elige qué necesitas compartir. Para controlar otro equipo desde aquí puedes dejar apagados los permisos de esta Mac.")
        if let status=store.status {
            VStack(alignment:.leading,spacing:17) {
                permissionRow(screen:true,granted:status.screenRecording)
                Divider()
                permissionRow(screen:false,granted:status.accessibility)
            }.card()
            VStack(alignment:.leading,spacing:15) {
                HStack(spacing:13) {
                    RoleIcon(symbol:"folder")
                    VStack(alignment:.leading,spacing:5) {
                        Text("Recibir archivos").font(.headline)
                        Guidance(text:"Al recibir un archivo, Kiwy usa Descargas o la carpeta elegida para ese equipo. Puedes cambiarla sin dar acceso a todo el disco.")
                    }
                    Spacer()
                    Button("Elegir carpeta…",action:folders)
                }
                DisclosureGroup("Si macOS bloquea la carpeta") {
                    VStack(alignment:.leading,spacing:7) {
                        StepLine(1,"En Configuración del Sistema, abre Privacidad y seguridad → Archivos y carpetas.")
                        StepLine(2,"Busca Kiwy Remote y activa la carpeta necesaria si aparece. También puedes elegir otra ubicación en Archivos recibidos.")
                        StepLine(3,"Vuelve a enviar el archivo y comprueba la carpeta de destino en Finder.")
                    }.padding(.top,8)
                }
                Divider()
                HStack(spacing:13) {
                    RoleIcon(symbol:"lock.open")
                    VStack(alignment:.leading,spacing:5) {
                        Text("Desbloqueo remoto · opcional").font(.headline)
                        Guidance(text:status.remoteUnlock ? "El servicio de teclado en la pantalla de bloqueo está listo." : "Para escribir tu contraseña cuando esta Mac está bloqueada, configura el servicio en Ajustes.")
                    }
                    Spacer()
                    Button("Ir a Ajustes",action:settings)
                }
            }.card()
            HStack {
                Button("Volver a comprobar") {Task {await store.refreshStatus()}}
                Spacer()
                Button("Mostrar Kiwy en Finder") {NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])}
            }
        } else {
            ProgressView("Comprobando permisos…")
            Button("Reintentar"){Task {await store.refreshStatus()}}
        }
    }

    private func permissionRow(screen:Bool,granted:Bool)->some View {
        let key=screen ? "screen":"control"
        let pane=screen ? "Grabación de pantalla y del audio del sistema":"Accesibilidad"
        let title=screen ? "Mostrar la pantalla":"Controlar el mouse y el teclado"
        let purpose=screen ? "El otro equipo podrá ver el monitor compartido y sus notificaciones." : "Permite que tus equipos autorizados hagan clic y escriban en esta Mac."
        return VStack(alignment:.leading,spacing:12) {
            HStack(alignment:.center,spacing:13) {
                RoleIcon(symbol:screen ? "display":"keyboard")
                VStack(alignment:.leading,spacing:4) {
                    Text(title).font(.headline).fixedSize(horizontal:false,vertical:true)
                    Text(pane).foregroundStyle(.secondary)
                }
                Spacer()
                StateBadge(text:granted ? "Permitido":"Pendiente",symbol:granted ? "checkmark.circle.fill":"circle.dashed",color:granted ? KiwyStyle.tint:.secondary)
            }
            Guidance(text:purpose)
            HStack {
                if !granted {
                    Button(options.requested.contains(key) ? "Abrir Configuración":"Solicitar permiso") {
                        options.expanded=key
                        options.requested.insert(key)
                        permission(key)
                        Task {await store.refreshStatus()}
                    }.buttonStyle(KiwyAction())
                        .accessibilityLabel("Solicitar permiso de "+pane)
                }
                Button(options.expanded==key ? "Ocultar pasos":"Ver pasos") {options.expanded=options.expanded==key ? nil:key}
                    .accessibilityLabel((options.expanded==key ? "Ocultar pasos de ":"Ver pasos de ")+pane)
            }
            if options.expanded==key {
                VStack(alignment:.leading,spacing:8) {
                    StepLine(1,"Abre Configuración del Sistema → Privacidad y seguridad → "+pane+".")
                    StepLine(2,"Busca Kiwy Remote y activa el interruptor. Para retirar el permiso, desactívalo.")
                    StepLine(3,screen ? "Si macOS pide volver a abrir Kiwy Remote, termina antes tus sesiones y acepta. Regresa a Permisos para verificar." : "Confirma el cambio en macOS si te lo pide. Regresa aquí y pulsa Volver a comprobar.")
                    Guidance(text:"Si falta la app, pulsa + y elige Kiwy Remote en Aplicaciones. Usa Mostrar Kiwy en Finder para identificar la copia que estás usando.")
                }.padding(13).frame(maxWidth:.infinity,alignment:.leading)
                    .background(KiwyStyle.tint.opacity(0.06),in:RoundedRectangle(cornerRadius:12))
            }
        }
    }
}
