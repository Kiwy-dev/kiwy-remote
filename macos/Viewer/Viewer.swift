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
    let windowsCertificate:String?
    let temporaryHost, canRemember: Bool?
    let grantExpires: Double?
    let name, login, tailnet, url: String?
    let devices: [Device]?
    struct Session: Decodable, Identifiable {
        let id, name, browser: String
        let current: Bool
        let expires: Double
    }
    let sessions: [Session]?
}
struct Answer: Decodable { let sessionID, sdp: String }
struct Empty: Decodable {}
struct AlertMessage: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription=message }
}
private final class EndpointRedirectGuard: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}

final class PrivateEndpoint {
    static let local=URL(string:"http://127.0.0.1:17581")!
    let url: URL
    let session: URLSession
    @MainActor var fileDeviceID: String?
    init(_ url: URL) {
        self.url = url
        let config=URLSessionConfiguration.default
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        config.timeoutIntervalForRequest=12
        session = URLSession(configuration:config,delegate:EndpointRedirectGuard(),delegateQueue:nil)
    }
    deinit { session.finishTasksAndInvalidate() }
    func request<T:Decodable>(_ route:String, _ body:[String:Any]?=nil, delete:Bool=false) async throws -> T {
        var r=URLRequest(url:url.appendingPathComponent(route))
        r.setValue(url.absoluteString, forHTTPHeaderField:"Origin")
        r.setValue("KiwyMac/0.5", forHTTPHeaderField:"User-Agent")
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
        return try JSONDecoder().decode(T.self,from:data.isEmpty ? Data("{}".utf8):data)
    }
}

@MainActor final class Directory: ObservableObject {
    @Published var account: Login?
    @Published var message="" {
        didSet {
            guard !message.isEmpty,message != oldValue,let window=NSApp.keyWindow else{return}
            NSAccessibility.post(element:window,notification:.announcementRequested,
                                 userInfo:[.announcement:message,.priority:NSAccessibilityPriorityLevel.medium.rawValue])
        }
    }
    @Published var pending: Device?
    @Published var busy=false
    @Published var remember=false
    @Published var temporaryHost=false
    @Published var grantExpires: Date?
    @Published var pairing=false
    @Published var qr:NSImage?
    @Published var permissionHelp=false
    @Published var copied=false
    let origin: URL
    lazy var endpoint = PrivateEndpoint(origin)
    private var desktop: DesktopWindow?
    var windowsDesktop:WindowsDesktop?
    func run(_ work:@escaping () async throws -> Void) {
        guard !busy else {return}
        busy=true;message=""
        generation += 1
        job = Task {
            defer { busy=false; loaded=true; job=nil }
            do {try await work()}
            catch let error as URLError where self.origin != PrivateEndpoint.local && [.cannotConnectToHost, .cannotFindHost, .timedOut, .notConnectedToInternet].contains(error.code) {
                message="No pude conectar. Revisa que Tailscale y Kiwy Remote estén abiertos en el otro equipo y que tengas permiso."
            }
            catch {message=error.localizedDescription}
        }
    }
    struct Status: Decodable {
        let connections: Int
        let networkError, displayError, lastSessionError: String?
        let accessibility, screenRecording, remoteUnlock, unlockPending, unlockRegistered, launchAtLogin: Bool
        let url: String?
        struct Direct: Decodable {
            let enabled: Bool
            let port: Int
        }
        let direct: Direct
    }
    @Published var status: Status?
    @Published var loaded = false
    private var generation = 0
    private var job: Task<Void,Never>?
    var hasViewer: Bool { desktop != nil || windowsDesktop != nil }
    func cancelRequest() {
        generation += 1
        job?.cancel()
    }
    func cancel() {
        cancelRequest()
        closeDesktop()
    }
    func closeDesktop() { desktop?.close(); desktop=nil;windowsDesktop?.close();windowsDesktop=nil }

    func refreshStatus() async {
        let activity:Status?=try? await endpoint.request("api/status")
        if !Task.isCancelled {status=activity}
    }
    func poll() async {
        while !Task.isCancelled {
            if !busy && pending == nil {
                let epoch=generation
                let api=endpoint
                await refreshStatus()
                guard !Task.isCancelled else {return}
                let latest: Login?
                do { latest = try await api.request("kiwy/me") }
                catch {
                    latest = nil
                    if !Task.isCancelled && !busy && generation == epoch {
                        if origin == PrivateEndpoint.local {
                            account=nil; qr=nil; pairing=false; copied=false; pending=nil
                        }
                        loaded=true; message = error.localizedDescription
                    }
                }
                if !Task.isCancelled && !busy && pending == nil && generation == epoch, let latest {
                    loaded = true
                    if account == nil && latest.authenticated { message = "" }
                    apply(latest)
                }
            }
            try? await Task.sleep(nanoseconds:5_000_000_000)
        }
    }
    private func apply(_ reply:Login){
        if origin == PrivateEndpoint.local && reply.url != account?.url {qr=reply.url.flatMap(Pairing.code)}
        temporaryHost = reply.canRemember == false || reply.temporaryHost == true
        grantExpires = reply.grantExpires.flatMap { $0>0 ? Date(timeIntervalSince1970:$0) : nil }
        if temporaryHost { remember=false }
        account=reply.authenticated ? reply:nil
    }
    func update(_ action:String="me",_ data:[String:Any]?=nil, connectAfter:Bool=false) {
        run {
            if action=="logout" {
                self.closeDesktop()
                let _:Empty=try await self.endpoint.request("kiwy/logout",[:])
                self.account=nil; self.remember=false;self.grantExpires=nil; self.qr=nil; self.pairing=false; self.copied=false
                return
            }
            let reply:Login=try await self.endpoint.request("kiwy/"+action,data)
            try Task.checkCancellation()
            self.apply(reply)
            if connectAfter && self.origin != PrivateEndpoint.local && reply.authenticated,
               let host=reply.devices?.first(where: { $0.host && !$0.viewer && $0.online }), host.os.lowercased() != "windows" {
                try await self.openDesktop(host)
            }
        }
    }
    init(origin: URL = PrivateEndpoint.local) {
        self.origin = origin
    }
    func connect(_ device:Device) {
        guard device.host && !device.viewer else {return}
        run { try await self.openDesktop(device) }
    }
    private func openDesktop(_ device:Device) async throws {
        let api=self.endpoint
        let status:DesktopStatus=try await api.request("api/status")
        try Task.checkCancellation()
        let windows = device.os.lowercased() == "windows"
        if let problem=status.problem(windows:windows) { throw AlertMessage(problem) }
        self.closeDesktop()
        api.fileDeviceID=device.id
        let window=DesktopWindow(title:device.name,api:api,windows:windows,status:status)
        self.desktop=window
        window.start()
    }
}
