import SwiftUI

struct DirectoryView: View {
    @ObservedObject var store: Directory
    let sharing: Bool
    let open: (String) -> Void
    let back: () -> Void
    let permissions, folders:()->Void
    var local: Bool { store.origin == PrivateEndpoint.local }

    var body: some View {
        VStack(alignment:.leading,spacing:16) {
            if !local {
                PageHeading("Conexión privada","Comprueba el nombre del equipo antes de conectarte.")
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
                PageHeading("Compartir esta Mac","Autoriza solo equipos de confianza en tu red de Tailscale. Las personas autorizadas también podrán intercambiar archivos y texto.")
                ShareGuide(store:store,permissions:permissions,folders:folders)
            }
            if !store.message.isEmpty {
                Notice(message:store.message)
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
                    if !local,let session=info.sessions?.first(where:{$0.current}) {
                        Text("Sesión hasta "+Date(timeIntervalSince1970:session.expires).formatted())
                            .foregroundStyle(.secondary)
                    }
                    devices(info).disabled(store.busy)
                }
            } else if store.loaded && !store.busy {
                VStack(alignment:.leading,spacing:14) {
                    SectionCaption(local ? "Inicia sesión en Kiwy" : "Autoriza esta Mac en el otro equipo")
                    if local {
                        Guidance(text:"Usa la cuenta activa de Tailscale. Al iniciar sesión podrás ver tus equipos y elegir quién puede conectarse.")
                    } else {
                        StepLine(1,"En el equipo remoto abre Kiwy Remote → Compartir. Busca esta Mac y autoriza su acceso.")
                        StepLine(2,"Vuelve aquí y pulsa Continuar con Tailscale.")
                    }
                    if store.temporaryHost {
                        Text("Autorización temporal · sesión de hasta 8 horas. Pide al anfitrión que renueve el permiso si vence.")
                        if let expiry=store.grantExpires {Text("Permiso hasta "+expiry.formatted())}
                    } else {
                        Toggle("Recordarme hasta 30 días",isOn:$store.remember)
                    }
                    Button("Continuar con Tailscale"){
                        store.update("login",["remember":store.remember],connectAfter:!local)
                    }.buttonStyle(KiwyAction())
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
            Text("Elige un equipo de la red. Abre Kiwy Remote en el otro equipo y autoriza esta Mac.")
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
                    Text(d.os+" · "+(d.online ? (local ? "En VPN · acceso sin comprobar" : "Kiwy autorizado"):"Sin conexión")).foregroundStyle(.secondary)
                        .fixedSize(horizontal:false,vertical:true)
                }.help(d.details)
                Spacer()
                Button { store.update("favorite",["id":d.id,"enabled":!d.favorite]) } label:{
                    Image(systemName:d.favorite ? "star.fill":"star").foregroundStyle(.orange)
                }.buttonStyle(.plain).accessibilityLabel("Favorito "+d.name).accessibilityValue(d.favorite ? "Sí":"No").help("Mostrar favoritos primero")
                if d.host && d.os.lowercased()=="windows" && !local {
                    Button("Entrar a Windows"){store.enterWindows(d)}.disabled(!d.online).accessibilityLabel("Entrar a Windows en "+d.name)
                }
                Button("Conectar") {
                    if d.host {store.connect(d)} else {open(d.url)}
                }.buttonStyle(KiwyAction()).disabled(!d.online).accessibilityLabel(("Conectar a ")+d.name)
            }.card()
        }
    }
}

struct ShareGuide: View {
    @ObservedObject var store:Directory
    let permissions,folders:()->Void
    var body:some View {
        VStack(alignment:.leading,spacing:13) {
            if let status=store.status {
                let connected=status.url.flatMap(PrivateAddress.parse) != nil
                HStack {
                    SectionCaption(ComputerName.local)
                    Spacer()
                    StateBadge(text:status.connections == 1 ? "1 conexión":"\(status.connections) conexiones",symbol:"display")
                }
                Divider()
                check("Pantalla y control",icon:"desktopcomputer",ready:status.screenRecording && status.accessibility,
                      detail:status.screenRecording ? (status.accessibility ? "Tus equipos autorizados pueden ver y controlar la pantalla." : "Solo pantalla. Permite Accesibilidad para usar el mouse y el teclado.") : "Permite grabar la pantalla para que el otro equipo pueda verla.",
                      button:"Permisos",action:permissions)
                Divider()
                check("Red privada",icon:"network",ready:connected,
                      detail:connected ? (store.account == nil ? "Tailscale conectado. Inicia sesión en Kiwy para administrar el acceso.":"Tailscale conectado. Puedes vincular un equipo de esta cuenta."):"Abre Tailscale e inicia sesión en esta Mac y en el otro equipo con la misma cuenta.",
                      button:connected ? nil:"Abrir Tailscale",action:{
                          if let app=NSWorkspace.shared.urlForApplication(withBundleIdentifier:"io.tailscale.ipn.macos") ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier:"io.tailscale.ipn.macsys") {
                              NSWorkspace.shared.open(app)
                          } else {store.message="Instala Tailscale o ábrelo desde Aplicaciones. Para compartir imagen con un código, elige Asistencia sin VPN."}
                      })
                Divider()
                check("Archivos entrantes",icon:"folder",ready:nil,
                      detail:"La carpeta predeterminada es Descargas. Puedes definir otra por equipo.",button:"Ver carpetas",action:folders)
                if let message=status.networkError,!message.isEmpty {Notice(message:message)}
                if let message=status.displayError,!message.isEmpty {Notice(message:message)}
                if let message=status.lastSessionError,!message.isEmpty {Notice(message:"Última sesión · "+message)}
            } else {
                ProgressView("Comprobando esta Mac…")
            }
        }.card()
        Guidance(text:"Con ⌘W cierras la ventana y sigues disponible. Para terminar todas las conexiones de Kiwy Remote, usa ⌘Q.")
    }
    private func check(_ title:String,icon:String,ready:Bool?,detail:String,button:String?,action:@escaping()->Void)->some View {
        HStack(spacing:14) {
            RoleIcon(symbol:icon)
            VStack(alignment:.leading,spacing:4) {
                HStack(spacing:6) {
                    Text(title).font(.headline)
                    if let ready {
                        Label(ready ? "Listo":"Pendiente",systemImage:ready ? "checkmark.circle.fill":"circle.dashed")
                            .foregroundStyle(ready ? KiwyStyle.tint:Color.secondary).font(.callout)
                    }
                }
                Guidance(text:detail)
            }
            Spacer()
            if let button {Button(button,action:action)}
        }
    }
}
