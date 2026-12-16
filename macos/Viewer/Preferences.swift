import SwiftUI
import ServiceManagement

struct Preferences: View {
    @ObservedObject var store:Directory
    let unlock:(Bool)throws->Void
    final class Options: ObservableObject {
        @Published var port=""
        @Published var saved=false
        @Published var sessions=false
        @Published var network=false
    }
    @StateObject private var options=Options()

    var body: some View {
        Text("Ajustes").font(.title.bold())
        if !store.message.isEmpty { Text(store.message).foregroundStyle(.secondary) }
        if let status=store.status {
            VStack(alignment:.leading,spacing:14) {
                if status.unlockPending {
                    HStack {
                        VStack(alignment:.leading, spacing:4) {
                            Text("Desbloqueo remoto").font(.headline)
                            Text("Pendiente de aprobación en macOS.").foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Cancelar solicitud") {
                            store.run {
                                try unlock(false)
                                await store.refreshStatus()
                            }
                        }
                        Button("Abrir Ajustes"){ SMAppService.openSystemSettingsLoginItems() }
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
                Text("Permite usar el teclado en la pantalla de bloqueo. Tu Mac debe estar despierta y seguirá pidiendo tu contraseña.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                Divider()
                Toggle("Abrir Kiwy Remote al iniciar sesión",isOn:Binding(get:{status.launchAtLogin},set:{ enabled in
                    store.run {
                        if enabled { try SMAppService.mainApp.register() }
                        else { try await SMAppService.mainApp.unregister() }
                        await store.refreshStatus()
                    }
                }))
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
                                    Button("Cerrar"){store.update("revoke",["id":session.id])}
                                }
                            }.padding(.top,8)
                        }
                    }
                }.card().disabled(store.busy)
            }
            DisclosureGroup("Red local avanzada",isExpanded:$options.network) {
                VStack(alignment:.leading,spacing:12) {
                    Text("Para Tailscale, deja esta opción apagada. El acceso directo también acepta conexiones en tu red local mediante un enlace secreto.")
                        .foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                    Toggle("Permitir acceso directo",isOn:Binding(get:{status.direct.enabled},set:{ direct(["enabled":$0]) }))
                    HStack {
                        TextField("Puerto",text:$options.port).frame(width:85)
                        Button("Aplicar puerto") { if let value=Int(options.port) {direct(["port":value])} }
                            .disabled(!(1024...65535).contains(Int(options.port) ?? 0) || Int(options.port)==status.direct.port)
                        Spacer()
                        if status.direct.enabled {
                            Button(options.saved ? "Copiado":"Copiar enlace local") {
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
