import SwiftUI
import ServiceManagement

@MainActor
private struct UpdateCard: View {
    @ObservedObject private var updates = KiwyUpdates.shared
    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            HStack(spacing:12) {
                RoleIcon(symbol:"arrow.triangle.2.circlepath")
                VStack(alignment:.leading,spacing:4) {
                    Text("Actualizaciones").font(.headline).accessibilityAddTraits(.isHeader)
                    Text("Kiwy Remote "+updates.installed+" · macOS").foregroundStyle(.secondary)
                }
                Spacer()
                if updates.checking { ProgressView().controlSize(.small).accessibilityLabel("Consultando GitHub") }
                Button("Buscar actualizaciones") { updates.check() }
                    .disabled(updates.checking)
                    .accessibilityHint("Consulta las publicaciones de Kiwy Remote para Mac en GitHub.")
            }
            Guidance(text:updates.status)
            if let release = updates.available {
                Link(destination:release.page) {
                    Label("Ver versión "+release.version+" en GitHub",systemImage:"arrow.up.right.square")
                }.buttonStyle(KiwyAction())
                    .accessibilityHint("Abre la publicación en tu navegador. La instalación es manual.")
                DisclosureGroup("SHA-256 del DMG publicado") {
                    Text(release.sha256).font(.system(.caption,design:.monospaced)).textSelection(.enabled)
                        .fixedSize(horizontal:false,vertical:true)
                }
            }
        }.card()
    }
}

@MainActor
struct Preferences: View {
    @ObservedObject var store:Directory
    let unlock:(Bool)throws->Void
    final class Options: ObservableObject {
        @Published var showFolders=false
        @Published var port=""
        @Published var saved=false
        @Published var sessions=false
        @Published var network=false
    }

    @StateObject private var options=Options()
    @AppStorage("KiwyReleaseF9") private var useF9=false
    @AppStorage("KiwyMapCommand") private var mapCommand=false

    var body: some View {
        PageHeading("Ajustes","Personaliza el visor, los archivos recibidos y el acceso a esta Mac.")
        UpdateCard()
        HStack(spacing:12) {
            RoleIcon(symbol:"folder")
            VStack(alignment:.leading,spacing:4) {
                Text("Archivos recibidos").font(.headline)
                Guidance(text:"Revisa el destino de los archivos enviados desde cada equipo o elige otra carpeta.")
            }
            Spacer()
            Button {options.showFolders=true} label:{Label("Carpetas de recepción…",systemImage:"folder")}
                .sheet(isPresented:$options.showFolders){ReceiveFoldersView()}
        }.card()
        if !store.message.isEmpty { Text(store.message).foregroundStyle(.secondary) }
        VStack(alignment:.leading,spacing:10) {
            SectionCaption("Control remoto y accesibilidad")
            Picker("Volver a los controles locales",selection:$useF9) {
                Text("F8").tag(false)
                Text("F9").tag(true)
            }.pickerStyle(.segmented)
            Text("Si las teclas controlan multimedia, mantén Fn al pulsar la tecla elegida. Para leer la pantalla remota activa su lector de pantalla y el audio de la sesión de asistencia. RDP funciona sin audio.").fixedSize(horizontal:false,vertical:true)
            Toggle("Usar ⌘ como Ctrl en Windows en la próxima conexión",isOn:$mapCommand)
        }.card()
        if let status=store.status {
            VStack(alignment:.leading,spacing:14) {
                SectionCaption("Acceso a esta Mac")
                if status.unlockPending {
                    HStack {
                        VStack(alignment:.leading, spacing:4) {
                            Text("Desbloqueo remoto").font(.headline)
                            Text("En Configuración del Sistema → General → Elementos de inicio, permite la actividad en segundo plano de Kiwy Remote.").foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Cancelar solicitud") {
                            store.run {
                                try unlock(false)
                                await store.refreshStatus()
                            }
                        }
                        Button("Abrir Configuración"){ SMAppService.openSystemSettingsLoginItems() }
                    }
                } else {
                    Toggle("Desbloqueo remoto",isOn:Binding(get:{status.unlockRegistered},set:{ enabled in
                        store.run {
                            try unlock(enabled)
                            await store.refreshStatus()
                        }
                    }))
                }
                if status.unlockRegistered && !status.remoteUnlock {
                    Label("El servicio tiene permiso, pero todavía no responde.",systemImage:"exclamationmark.triangle")
                        .foregroundStyle(.orange)
                } else if status.remoteUnlock {
                    Label("Servicio de desbloqueo listo",systemImage:"checkmark.circle.fill").foregroundStyle(.green)
                }
                Text("Permite usar el teclado en la pantalla de bloqueo. Requiere una sesión iniciada y una Mac despierta. No desbloquea FileVault tras un reinicio. macOS seguirá pidiendo tu contraseña.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                Divider()
                Toggle("Abrir Kiwy Remote al iniciar sesión",isOn:Binding(get:{status.launchAtLogin},set:{ enabled in
                    store.run {
                        if enabled { try SMAppService.mainApp.register() }
                        else { try await SMAppService.mainApp.unregister() }
                        await store.refreshStatus()
                    }
                }))
                Guidance(text:"Al iniciar sesión, Kiwy queda disponible en la barra de menús. Para ver la ventana, pulsa el icono de Kiwy Remote.")
            }.toggleStyle(.switch).card().disabled(store.busy)
            if let info=store.account {
                VStack(alignment:.leading,spacing:14) {
                    HStack {
                        Text(info.login ?? "Tailscale").lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Button("Cerrar sesión"){ store.update("logout") }
                    }
                    DisclosureGroup("Sesiones",isExpanded:$options.sessions) {
                        ForEach(info.sessions ?? []) { session in
                            HStack {
                                Text(session.name+" · "+session.browser).lineLimit(1)
                                Spacer()
                                Text(Date(timeIntervalSince1970:session.expires),style:.date).foregroundStyle(.secondary)
                                if session.current {Text("En uso")} else {
                                    Button("Cerrar"){store.update("revoke",["id":session.id])}.accessibilityLabel("Cerrar la sesión de "+session.name+" · "+session.browser)
                                }
                            }.padding(.top,8)
                        }
                    }
                }.card().disabled(store.busy)
            }
            DisclosureGroup("Red local avanzada",isExpanded:$options.network) {
                VStack(alignment:.leading,spacing:12) {
                    Text("Para Tailscale, deja esta opción apagada. El acceso directo también acepta conexiones en tu red local mediante un enlace secreto exclusivo para navegador. Para el visor nativo, copia el enlace HTTPS en Vincular dispositivo.")
                        .foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                    Toggle("Permitir acceso directo",isOn:Binding(get:{status.direct.enabled},set:{ direct(["enabled":$0]) }))
                    HStack {
                        TextField("Puerto",text:$options.port).frame(width:85)
                        Button("Aplicar puerto") { if let value=Int(options.port) {direct(["port":value])} }
                            .disabled(!(1024...65535).contains(Int(options.port) ?? 0) || Int(options.port)==status.direct.port)
                        Spacer()
                        if status.direct.enabled {
                            Button(options.saved ? "Copiado":"Copiar para navegador") {
                                store.run {
                                    struct Details: Decodable {
                                        struct Direct: Decodable { let urls:[String]? }
                                        let direct: Direct
                                    }
                                    let details:Details=try await store.endpoint.request("api/status")
                                    guard let address=details.direct.urls?.first else {throw AlertMessage("Sin dirección local.")}
                                    NSPasteboard.general.clearContents()
                                    options.saved=NSPasteboard.general.setString(address,forType:.string)
                                }
                            }
                            Button("Renovar enlace"){direct(["rotateToken":true])}
                        }
                    }
                }.padding(.top,10)
            }.card().disabled(store.busy).onAppear { options.port=String(status.direct.port) }
        }
    }
    func direct(_ values:[String:Any]) {
        options.saved=false
        store.run {
            let _:Empty=try await store.endpoint.request("api/direct",values)
            await store.refreshStatus()
        }
    }
}
