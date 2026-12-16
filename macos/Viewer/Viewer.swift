import SwiftUI
import AppKit
import WebRTC

struct Device: Decodable, Identifiable {
    let id, name, os, ip, url: String
    let host, favorite, mine, online, viewer, allowed: Bool
    var details: String { [os, ip, mine ? "Propio":"Compartido"].joined(separator:" · ") }
}
struct Login: Decodable {
    let authenticated: Bool
    let name, login, tailnet, url: String?
    let devices: [Device]?
    struct Session: Decodable, Identifiable {
        let id, name, browser: String
        let current: Bool
        let expires: Double
    }
    let sessions: [Session]?
}
struct DesktopStatus: Decodable {
    struct Display: Decodable { let id: String }
    let displays: [Display]
    let screenRecording: Bool?
}
struct Answer: Decodable { let sessionID, sdp: String }
struct Empty: Decodable {}
struct AlertMessage: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription=message }
}
final class PrivateEndpoint: NSObject, URLSessionTaskDelegate {
    static let local=URL(string:"http://127.0.0.1:17581")!
    let url: URL
    init(_ url: URL) { self.url=url }
    lazy var session: URLSession = {
        let config=URLSessionConfiguration.default
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        config.timeoutIntervalForRequest=12
        return URLSession(configuration:config,delegate:self,delegateQueue:nil)
    }()
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
    func request<T:Decodable>(_ route:String, _ body:[String:Any]?=nil, delete:Bool=false) async throws -> T {
        var r=URLRequest(url:url.appendingPathComponent(route))
        r.setValue(url.absoluteString, forHTTPHeaderField:"Origin")
        r.setValue("KiwyMac/0.3", forHTTPHeaderField:"User-Agent")
        if let body {
            r.httpMethod="POST"
            r.httpBody=try JSONSerialization.data(withJSONObject:body)
            r.setValue("application/json",forHTTPHeaderField:"Content-Type")
        } else if delete { r.httpMethod="DELETE" }
        let (data,response)=try await session.data(for:r)
        guard let http=response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let object=try? JSONSerialization.jsonObject(with:data) as? [String:Any]
            throw AlertMessage(object?["error"] as? String ?? "Este equipo necesita un anfitrión Kiwy Remote compatible.")
        }
        return try JSONDecoder().decode(T.self,from:data)
    }
}

@MainActor final class Directory: ObservableObject {
    @Published var account: Login?
    @Published var message=""
    @Published var pending: Device?
    @Published var busy=false
    @Published var remember=false
    @Published var pairing=false
    @Published var active:Int?
    @Published var qr:NSImage?
    @Published var onlyStars=false
    @Published var origin=PrivateEndpoint.local
    private var endpoints: [URL:PrivateEndpoint]=[:]
    private var desktop: DesktopWindow?
    var endpoint: PrivateEndpoint {
        if let existing=endpoints[origin] {return existing}
        let next=PrivateEndpoint(origin)
        endpoints[origin]=next
        return next
    }
    func run(_ work:@escaping () async throws -> Void) {
        guard !busy else {return}
        busy=true;message=""
        Task {
            defer { busy=false }
            do {try await work()}
            catch {message=error.localizedDescription}
        }
    }
    private struct ActivityCount:Decodable {let connections:Int}
    func poll() async {
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds:5_000_000_000)
            guard !Task.isCancelled,origin==PrivateEndpoint.local,account != nil,!busy,pending==nil else {continue}
            let api=endpoint
            let activity:ActivityCount?=try? await api.request("api/status")
            let latest:Login?=try? await api.request("kiwy/me")
            if !busy && account != nil && api===endpoint,let latest {
                active=activity?.connections
                apply(latest)
            }
        }
    }
    private func apply(_ reply:Login){
        if reply.url != account?.url || qr==nil {qr=reply.url.flatMap(Pairing.code)}
        account=reply.authenticated ? reply:nil
    }
    func update(_ action:String="me",_ data:[String:Any]?=nil) {
        run {
            if action=="logout" {
                self.desktop?.close()
                let _:Empty=try await self.endpoint.request("kiwy/logout",[:])
                self.account=nil; self.remember=false
                return
            }
            let reply:Login=try await self.endpoint.request("kiwy/"+action,data)
            self.apply(reply)
        }
    }
    func choose(_ url:URL) {
        guard !busy else {return}
        if url != PrivateEndpoint.local {
            guard url.scheme=="https",url.host?.hasSuffix(".ts.net")==true,url.port==7443,
                  url.user==nil,url.password==nil,url.query==nil,url.fragment==nil,
                  let host=url.host,let base=URL(string:"https://\(host):7443") else {return}
            origin=base
        } else { origin=url }
        remember=false;account=nil;qr=nil;active=nil;pairing=false;onlyStars=false;update()
    }
    func connect(_ device:Device) {
        guard device.host && !device.viewer else {return}
        run {
            let api=self.endpoint
            let status:DesktopStatus=try await api.request("api/status")
            guard let display=status.displays.first,status.screenRecording != false else {
                throw AlertMessage("Comprueba el permiso de pantalla en el anfitrión.")
            }
            self.desktop?.close()
            let window=DesktopWindow(title:device.name,api:api)
            self.desktop=window
            do {try await window.connect(display:display.id)}
            catch {window.close();throw error}
        }
    }
}

struct DirectoryView: View {
    @StateObject var store=Directory()
    var local: Bool {store.origin==PrivateEndpoint.local}
    var body: some View {
        VStack(alignment:.leading,spacing:16) {
            HStack {
                Image(nsImage:NSApp.applicationIconImage).resizable().frame(width:42,height:42)
                VStack(alignment:.leading) {
                    Text("Kiwy Remote").font(.title2.bold())
                    Text(local ? "Esta Mac" : store.origin.host ?? "").foregroundStyle(.secondary)
                }
                Spacer()
                if !local { Button("Volver a mi Mac"){store.choose(PrivateEndpoint.local)} }
                Button("Actualizar"){store.update()}
                if store.account != nil { Button("Cerrar sesión"){store.update("logout")} }
            }
            Divider()
            if let info=store.account {
                HStack {
                    VStack(alignment:.leading){
                        Text("Mis equipos").font(.title.bold())
                        Text(info.login ?? "").foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle("★ Favoritos",isOn:$store.onlyStars).toggleStyle(.button)
                    if let link=info.url,!link.isEmpty {
                        Button("Copiar enlace"){
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(link+"/",forType:.string)
                            store.message="Enlace privado copiado."
                        }
                    }
                }
                ScrollView {
                    VStack(alignment:.leading,spacing:8){
                        if local && !store.onlyStars {LinkedDevices(store:store,info:info)}
                        Text("Equipos de la VPN").font(.headline)
                        ForEach((info.devices ?? []).filter{!store.onlyStars || $0.favorite}.sorted{$0.favorite && !$1.favorite}) { d in row(d) }
                        Text("En línea indica conexión a Tailscale. Abrir otra computadora requiere Kiwy Remote y autorización en ese equipo.").font(.caption).foregroundStyle(.secondary)
                        Text("Sesiones").font(.title3.bold()).padding(.top,14)
                        ForEach(info.sessions ?? []) { session in
                            HStack {
                                Text(session.name+" · "+session.browser)
                                Spacer()
                                Text(Date(timeIntervalSince1970:session.expires),style:.date).foregroundStyle(.secondary)
                                if session.current {Text("En uso")} else if local {
                                    Button("Cerrar"){store.update("revoke",["id":session.id])}
                                }
                            }.padding(6)
                        }
                    }.padding(.trailing,8)
                }
            } else {
                Spacer()
                VStack(spacing:18) {
                    Image(systemName:"lock.shield").font(.system(size:50)).foregroundStyle(.teal)
                    Text("Acceso privado").font(.largeTitle.bold())
                    Text("Usa tu cuenta conectada a Tailscale para abrir tus equipos.")
                    Toggle("Recordarme durante 30 días",isOn:$store.remember)
                    Button("Continuar con Tailscale"){store.update("login",["remember":store.remember])}
                        .controlSize(.large).buttonStyle(.borderedProminent)
                }.frame(maxWidth:.infinity)
                Spacer()
            }
            if store.busy {ProgressView().controlSize(.small)}
            if !store.message.isEmpty {Text(store.message).foregroundStyle(.secondary).textSelection(.enabled)}
        }.padding(24).frame(minWidth:660,minHeight:490)
        .disabled(store.busy).onAppear {store.update()}.task {await store.poll()}
        .alert("Cambiar permiso de acceso",isPresented:Binding(get:{store.pending != nil},set:{if !$0 {store.pending=nil}}),presenting:store.pending){ d in
            Button(d.allowed ? "Retirar acceso":"Permitir"){store.update("allow",["id":d.id,"enabled":!d.allowed])}
            Button("Cancelar",role:.cancel){}
        }message:{d in Text(d.name+" · "+d.ip+(d.allowed ? " perderá acceso y sus sesiones." : " podrá controlar tu Mac y transferir archivos."))}
    }
    func row(_ d:Device)->some View {
        HStack(spacing:12){
            Button {store.update("favorite",["id":d.id,"enabled":!d.favorite])}label:{
                Image(systemName:d.favorite ? "star.fill":"star").foregroundStyle(.orange)
            }.buttonStyle(.plain).accessibilityLabel("Favorito "+d.name)
            Image(systemName:d.os.lowercased()=="android" ? "iphone":"desktopcomputer").font(.title2)
            VStack(alignment:.leading,spacing:4){
                Text(d.name).font(.headline)
                Text(d.details).foregroundStyle(.secondary).font(.caption)
            }
            Spacer()
            Circle().fill(d.online ? Color.green:Color.gray).frame(width:8,height:8)

            if d.online && !d.viewer && !d.url.isEmpty {
                if d.host {Button("Conectar"){store.connect(d)}.buttonStyle(.borderedProminent)}
                else if let url=URL(string:d.url) {Button("Abrir"){store.choose(url)}}
            }
        }.padding(12).background(.quaternary,in:RoundedRectangle(cornerRadius:12))
    }
}
@main struct ViewerApp:App {
    var body:some Scene {
        Window("Kiwy Remote · Mis equipos",id:"directory"){DirectoryView()}.defaultSize(width:790,height:670)
    }
}
