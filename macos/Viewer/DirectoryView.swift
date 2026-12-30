import SwiftUI

private extension Directory {
    var privateOrigin:URL? {
        guard let status,status.networkError?.isEmpty != false else{return nil}
        return status.url.flatMap(PrivateAddress.parse)
    }
}

struct TailscaleShortcuts:View {
    @ObservedObject var store:Directory
    let discover,share:()->Void

    var body:some View {
        if store.privateOrigin != nil {
            HStack(spacing:10) {
                Label("Tailscale",systemImage:"network").font(.headline).foregroundStyle(KiwyStyle.tint)
                Spacer()
                Button("Detectar equipos",action:discover)
                Button("Compartir esta Mac",action:share)
            }
            .padding(12)
            .background(KiwyStyle.tint.opacity(0.07),in:RoundedRectangle(cornerRadius:12))
        }
    }
}

struct DirectoryView: View {
    @ObservedObject var store: Directory
    private final class Checks:ObservableObject {
        @Published var results=[URL:Bool]()
        @Published var version=0
    }
    private struct Lookup:Equatable {
        let urls:[URL]
        let version:Int
    }
    @StateObject private var checks=Checks()
    @Environment(\.controlActiveState) private var windowState
    let sharing: Bool
    let open: (String) -> Void
    let back: () -> Void
    let permissions, folders:()->Void
    var local: Bool { store.origin == PrivateEndpoint.local }
    private var needsNetwork:Bool {
        guard local,let status=store.status else{return false}
        return status.url.flatMap(PrivateAddress.parse)==nil && status.networkError?.isEmpty==false
    }
    private var message:String {
        guard local else{return store.message}
        // The local account endpoint may still report the previous network state after reconnecting.
        switch store.message {
        case "Conecta Tailscale en la Mac e inténtalo de nuevo.", "Connect to Tailscale.", "Connect Tailscale to continue.":
            return store.status==nil ? "Conecta Tailscale en esta Mac." : ""
        default:return store.message
        }
    }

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
                PageHeading("Compartir por Tailscale","Autoriza solo equipos de confianza. Podrán controlar esta Mac e intercambiar archivos y texto.")
                ShareGuide(store:store,permissions:permissions,folders:folders)
            }
            if !message.isEmpty {Notice(message:message)}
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
            } else if needsNetwork {
                if !sharing {TailscaleSetup(store:store).card()}
            } else if store.loaded && !store.busy {
                VStack(alignment:.leading,spacing:14) {
                    SectionCaption(local ? "Acceso a tu red privada" : "Autoriza esta Mac en el otro equipo")
                    if local {
                        Guidance(text:"Usa tu cuenta de Tailscale para ver y autorizar equipos.")
                    } else {
                        StepLine(1,"En el otro equipo, abre las opciones de Tailscale en Kiwy Remote y autoriza esta Mac.")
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
            !d.viewer && TailscalePortal.desktop(d.os) && (local ? d.mine && !d.host : d.host && !d.url.isEmpty)
        }.sorted { $0.favorite && !$1.favorite }
        let origin=local && info.authenticated && !sharing ? store.privateOrigin:nil
        let targets=portalTargets(rows,origin:origin,accountURL:info.url)
        let urls=Array(Set(targets.values)).sorted{$0.absoluteString<$1.absoluteString}
        let lookup=Lookup(urls:windowState == .key ? Array(urls.prefix(TailscalePortal.limit)):[],version:checks.version)
        if local {
            HStack {
                Guidance(text:"Buscamos Kiwy en tus computadoras. Para conectarte, autoriza esta Mac en el otro equipo.")
                Spacer()
                if !urls.isEmpty {
                    Button {checks.version+=1} label:{Label("Actualizar",systemImage:"arrow.clockwise")}
                        .disabled(lookup.urls.isEmpty || lookup.urls.contains{checks.results[$0]==nil})
                }
            }
            .task(id:lookup) {
                guard !Task.isCancelled else{return}
                checks.results.removeAll()
                await TailscalePortal.check(lookup.urls) {url,ok in
                    if !Task.isCancelled {checks.results[url]=ok}
                }
            }
            if urls.count>TailscalePortal.limit {
                Guidance(text:"Se comprueban hasta \(TailscalePortal.limit) equipos por consulta. Puedes usar el enlace privado de los demás.")
            }
        }
        if rows.isEmpty {
            Text("No hay equipos disponibles. Puedes usar el enlace de Tailscale del otro equipo.").card()
        }
        ForEach(rows) { d in
            HStack(spacing:14) {
                Image(systemName:d.os.lowercased()=="macos" ? "laptopcomputer":"desktopcomputer")
                    .font(.title2).foregroundStyle(.tint).frame(width:36,height:36)
                VStack(alignment:.leading,spacing:4){
                    Text(d.name).font(.headline).lineLimit(1).truncationMode(.middle)
                    Text(d.os+" · "+availability(d,url:targets[d.id],lookup:lookup))
                        .foregroundStyle(targets[d.id].flatMap{checks.results[$0]}==true ? KiwyStyle.tint:Color.secondary)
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
                }.buttonStyle(KiwyAction()).disabled(!d.online || (local && targets[d.id]==nil)).accessibilityLabel(("Conectar a ")+d.name)
            }.card()
        }
    }

    private func portalTargets(_ rows:[Device],origin:URL?,accountURL:String?)->[String:URL] {
        guard let origin,accountURL.flatMap(PrivateAddress.parse)==origin else{return [:]}
        var targets=[String:URL]()
        for d in rows where d.online && d.mine && !d.host && !d.viewer {
            targets[d.id]=TailscalePortal.address(d.url,local:origin)
        }
        return targets
    }

    private func availability(_ device:Device,url:URL?,lookup:Lookup)->String {
        if !device.online {return "Sin conexión"}
        if !local {return "Kiwy autorizado"}
        guard let url,lookup.urls.contains(url) else{return "Kiwy sin comprobar"}
        guard let ok=checks.results[url] else{return "Comprobando Kiwy…"}
        return ok ? "Kiwy disponible":"No se pudo comprobar Kiwy"
    }
}

private struct TailscaleSetup:View {
    @ObservedObject var store:Directory
    private var detail:String {
        let error=store.status?.networkError ?? ""
        if error.contains("login.tailscale.com/admin/dns") {
            return "Activa MagicDNS y los certificados HTTPS en el panel de administración de Tailscale."
        }
        if error.contains("requires a private Serve route") {
            return "El puerto es público. Configura una ruta privada en Tailscale antes de compartir."
        }
        if error.contains("already serves a different application") {
            return "Otra aplicación usa el puerto de Tailscale. Revisa los detalles de red."
        }
        if error=="Tailscale is reconnecting..." {return "Esperando a que Tailscale vuelva a conectarse…"}
        return "Inicia sesión en Tailscale en ambos equipos con la misma cuenta."
    }
    private func open() {
        if let app=NSWorkspace.shared.urlForApplication(withBundleIdentifier:"io.tailscale.ipn.macos") ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier:"io.tailscale.ipn.macsys") {
            NSWorkspace.shared.open(app)
        } else {
            store.message="No encontré Tailscale en Aplicaciones. También puedes conectar por código desde Inicio."
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:8) {
            HStack(spacing:14) {
                RoleIcon(symbol:"network")
                VStack(alignment:.leading,spacing:4) {
                    Text("Red privada pendiente").font(.headline)
                    Guidance(text:detail)
                }
                Spacer()
                Button("Abrir Tailscale",action:open)
            }
            if let error=store.status?.networkError,!error.isEmpty,
               !["Connect to Tailscale.","Connect Tailscale to continue.","Tailscale is reconnecting..."].contains(error) {
                DisclosureGroup("Detalles de red") {Text(error).font(.callout).textSelection(.enabled)}
            }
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
                    if status.connections>0 {
                        StateBadge(text:status.connections == 1 ? "1 conexión":"\(status.connections) conexiones",symbol:"display")
                    } else if connected {
                        StateBadge(text:"Red conectada",symbol:"network")
                    }
                }
                Divider()
                if !connected {
                    TailscaleSetup(store:store)
                    Divider()
                }
                check("Pantalla y control",icon:"desktopcomputer",ready:status.screenRecording && status.accessibility,
                      detail:status.screenRecording ? (status.accessibility ? "" : "Activa Accesibilidad para usar el mouse y el teclado.") : "Permite la grabación de pantalla para compartir esta Mac.",
                      button:"Permisos",action:permissions)
                Divider()
                check("Archivos recibidos",icon:"folder",ready:nil,
                      detail:"Elige una carpeta para cada equipo.",button:"Ver carpetas",action:folders)
                if let message=status.displayError,!message.isEmpty {Notice(message:message)}
                if let message=status.lastSessionError,!message.isEmpty {Notice(message:"Última sesión · "+message)}
            } else {
                ProgressView("Comprobando esta Mac…")
            }
        }.card()
        if store.status?.url.flatMap(PrivateAddress.parse) != nil {
            Guidance(text:"Con ⌘W cierras la ventana y sigues disponible por Tailscale. Con ⌘Q terminas todas las conexiones.")
        }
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
                if !detail.isEmpty {Guidance(text:detail)}
            }
            Spacer()
            if let button {Button(button,action:action)}
        }
    }
}
