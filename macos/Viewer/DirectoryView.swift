import SwiftUI

struct DirectoryView: View {
    @ObservedObject var store: Directory
    let sharing: Bool
    let open: (String) -> Void
    let back: () -> Void
    let permission: (String) -> Void
    var local: Bool { store.origin == PrivateEndpoint.local }

    var body: some View {
        VStack(alignment:.leading,spacing:16) {
            if !local {
                HStack {
                    Button("Volver",action:back)
                    Text(store.origin.host ?? "").lineLimit(1).truncationMode(.middle)
                    Spacer()
                    if store.account != nil {
                        Button("Cerrar sesión"){ store.update("logout") }.disabled(store.busy)
                    }
                }
            }
            if sharing {
                Text("Acceso a esta Mac").font(.title.bold())
                ShareGuide(store:store, permission:permission)
            }
            if !store.message.isEmpty {
                Text(store.message).foregroundStyle(.secondary).textSelection(.enabled)
            }
            if !store.loaded || store.busy {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(local ? "Actualizando…" : "Conectando…").foregroundStyle(.secondary)
                }
            }
            if let info=store.account {
                if sharing {
                    LinkedDevices(store:store,info:info).disabled(store.busy)
                } else {
                    devices(info).disabled(store.busy)
                }
            } else if store.loaded && !store.busy {
                VStack(alignment:.leading,spacing:14) {
                    Text(local ? "Inicia sesión para ver tus equipos." : "El otro equipo debe autorizar a esta Mac.")
                        .font(.headline)
                    Toggle("Recordarme durante 30 días",isOn:$store.remember)
                    Button("Continuar con Tailscale"){
                        store.update("login",["remember":store.remember],connectAfter:!local)
                    }.controlSize(.large).buttonStyle(.borderedProminent)
                }.card()
            }
        }
        .alert("Cambiar permiso de acceso",isPresented:Binding(get:{store.pending != nil},set:{if !$0 {store.pending=nil}}),presenting:store.pending){ d in
            Button(d.allowed ? "Retirar acceso":"Permitir"){store.update("allow",["id":d.id,"enabled":!d.allowed])}
            Button("Cancelar",role:.cancel){}
        }message:{d in Text(d.name+" · "+d.ip+(d.allowed ? " perderá el acceso y sus sesiones." : " podrá controlar tu Mac y transferir archivos."))}
    }

    @ViewBuilder func devices(_ info:Login) -> some View {
        let rows=(info.devices ?? []).filter { d in
            !d.viewer && !d.url.isEmpty && (local || d.host)
        }.sorted { $0.favorite && !$1.favorite }
        if local {
            Text("Elige una computadora para controlarla desde esta Mac. Debe tener Kiwy Remote abierto y darte acceso.")
                .foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
        }
        if rows.isEmpty {
            Text("No hay computadoras en tu VPN. También puedes usar el enlace del otro equipo.").card()
        }
        ForEach(rows) { d in
            HStack(spacing:14) {
                Image(systemName:d.os.lowercased()=="macos" ? "laptopcomputer":"desktopcomputer")
                    .font(.title2).foregroundStyle(.tint).frame(width:36,height:36)
                VStack(alignment:.leading,spacing:4){
                    Text(d.name).font(.headline).lineLimit(1).truncationMode(.middle)
                    Text(d.os+" · "+(d.online ? "En VPN":"Sin conexión")).foregroundStyle(.secondary)
                }.help(d.details)
                Spacer()
                Button { store.update("favorite",["id":d.id,"enabled":!d.favorite]) } label:{
                    Image(systemName:d.favorite ? "star.fill":"star").foregroundStyle(.orange)
                }.buttonStyle(.plain).accessibilityLabel("Favorito "+d.name).help("Mostrar favoritos primero")
                if d.host && d.os.lowercased()=="windows" && !local {
                    Button("Entrar a Windows"){store.enterWindows(d)}.disabled(!d.online)
                }
                Button("Conectar") {
                    if d.host {store.connect(d)} else {open(d.url)}
                }.controlSize(.large).buttonStyle(.borderedProminent).disabled(!d.online)
            }.card()
        }
    }
}

struct ShareGuide: View {
    @ObservedObject var store: Directory
    let permission:(String)->Void
    var step: SharingStep {
        SharingStep.next(screen:store.status?.screenRecording, control:store.status?.accessibility,
                         connected:store.status?.url.flatMap(PrivateAddress.parse) != nil)
    }
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            switch step {
            case .waiting:
                Text("Comprobando permisos…").foregroundStyle(.secondary)
            case .screen, .control:
                let screen = step == .screen
                HStack(spacing:14) {
                    Image(systemName:screen ? "rectangle.on.rectangle":"cursorarrow.click")
                        .font(.title2).foregroundStyle(.orange).frame(width:30)
                    VStack(alignment:.leading,spacing:5) {
                        Text(screen ? "1 de 2 · Permite ver la pantalla" : "2 de 2 · Permite usar el mouse y el teclado")
                            .font(.headline)
                        Text(screen ? "Activa Kiwy Remote en Grabación de audio del sistema y pantalla." : "Activa Kiwy Remote en Accesibilidad.")
                            .foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                    }
                    Spacer()
                    Button("Abrir Ajustes") { permission(screen ? "screen":"control") }
                        .controlSize(.large).buttonStyle(.borderedProminent).fixedSize()
                }
                DisclosureGroup("¿Ya está activado?",isExpanded:$store.permissionHelp) {
                    VStack(alignment:.leading,spacing:8) {
                        Text("Si ya está azul, quita la entrada anterior de Kiwy Remote con el botón − y agrega la app de Aplicaciones con +. Cierra con ⌘Q y vuelve a abrirla.").fixedSize(horizontal:false,vertical:true)
                        HStack {
                            Button("Mostrar en Finder") { NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL]) }
                            Button("Volver a comprobar") { Task { await store.refreshStatus() } }
                        }
                    }.frame(maxWidth:.infinity,alignment:.leading).padding(.top,6)
                }.font(.callout)
            case .network:
                Label("Conecta Tailscale en esta Mac para compartirla.",systemImage:"network")
            case .ready:
                Label("Lista para conectarte", systemImage:"checkmark.circle.fill").font(.headline).foregroundStyle(.green)
                if let account=store.account {
                    let linked = account.devices?.contains { $0.mine && !$0.host && $0.allowed } == true
                    Text(linked ? "En el celular abre Kiwy Remote → Mis equipos → esta Mac → Conectar." :
                         "Pulsa Vincular dispositivo y escanea el QR desde Kiwy Remote en tu celular.")
                        .fixedSize(horizontal:false,vertical:true)
                }
            }
            if let n=store.status?.connections,n>0 {
                Label("Conexiones activas · \(n)",systemImage:"display").font(.headline)
            }
        }.card().onChange(of:step) { _ in store.permissionHelp=false }
    }
}
