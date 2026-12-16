import Foundation
import CryptoKit
import Security

// The directory belongs to the signed-in Tailscale account on this Mac.
// The server never accepts device IDs, owner IDs or login names as proof of identity.
struct KiwyNetwork: Sendable {
    struct Device: Sendable {
        let id: String
        let owner: String
        let name: String
        let os: String
        let online: Bool
        let ips: [String]
        let dns: String
        let tagged: Bool

        init?(_ row: [String: Any]) {
            guard let id = row["ID"] as? String, !id.isEmpty,
                  let user = row["UserID"] as? NSNumber,
                  let ips = row["TailscaleIPs"] as? [String], !ips.isEmpty else { return nil }
            self.id = id
            owner = user.stringValue
            self.ips = ips
            os = row["OS"] as? String ?? ""
            name = row["HostName"] as? String ?? os
            online = row["Online"] as? Bool == true
            tagged = !((row["Tags"] as? [String]) ?? []).isEmpty
            dns = (row["DNSName"] as? String ?? "").trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased()
        }

        var url: String? {
            guard ["macos", "windows", "linux"].contains(os.lowercased()), dns.hasSuffix(".ts.net"),
                  dns.range(of: #"^[a-z0-9-]+(?:\.[a-z0-9-]+)+$"#, options: .regularExpression) != nil else { return nil }
            return "https://\(dns):7443/"
        }
    }

    let host: Device
    let peers: [Device]
    let scope: String
    let login: String
    let name: String
    let tailnet: String

    init(data: Data) throws {
        guard let d = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              d["BackendState"] as? String == "Running",
              let row = d["Self"] as? [String: Any], let host = Device(row), host.online, !host.tagged,
              let net = d["CurrentTailnet"] as? [String: Any],
              let network = (net["StableID"] ?? net["MagicDNSSuffix"]) as? String, !network.isEmpty,
              let users = d["User"] as? [String: Any], let user = users[host.owner] as? [String: Any],
              let login = user["LoginName"] as? String, !login.isEmpty
        else { throw Failure.offline }
        self.host = host
        self.login = login
        self.name = user["DisplayName"] as? String ?? login
        tailnet = net["Name"] as? String ?? host.dns
        scope = network + "/" + host.owner + "/" + host.id
        peers = ((d["Peer"] as? [String: [String: Any]]) ?? [:]).values.compactMap(Device.init)
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    enum Failure: Error { case offline }

    func viewer(local: Bool, ip: String?, identity: String?) -> Device? {
        if local { return host }
        guard let ip, let identity, !identity.isEmpty, identity.lowercased() == login.lowercased() else { return nil }
        return peers.first { $0.ips.contains(ip) && $0.owner == host.owner && !$0.tagged }
    }
}

struct KiwyAccounts {
    struct Session: Codable {
        let id: String
        let digest: String
        let scope: String
        let device: String
        let browser: String
        let created: Date
        let expires: Date
        let remember: Bool
    }
    private struct Store: Codable {
        var favorites: [String: Set<String>] = [:]
        var allowed: [String: Set<String>] = [:]
        var sessions: [Session] = []
    }
    private let file: URL
    private var state = Store()
    static let fileURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Kiwy Remote/accounts.json")

    init(file: URL = fileURL) {
        self.file = file
        if let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode(Store.self, from: data) {
            state = saved
        }
    }

    private mutating func save(_ next: Store, now: Date) throws {
        var live = next
        live.sessions.removeAll { $0.expires <= now }
        var disk = live
        disk.sessions.removeAll { !$0.remember }
        let directory = file.deletingLastPathComponent()
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        try JSONEncoder().encode(disk).write(to: file, options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        state = live
    }

    static func cookieName(local: Bool) -> String { local ? "kiwy_local" : "__Host-kiwy" }
    static func cookie(local: Bool, value: String, age: Int?) -> String {
        cookieName(local: local) + "=" + value + "; Path=/; HttpOnly; SameSite=Lax" +
            (local ? "" : "; Secure") + (age.map { "; Max-Age=\($0)" } ?? "")
    }
    static func digest(_ raw: String) -> String {
        Data(SHA256.hash(data: Data(raw.utf8))).base64EncodedString()
    }
    func authorized(_ peer: KiwyNetwork.Device, in net: KiwyNetwork) -> Bool {
        peer.id == net.host.id || (peer.owner == net.host.owner && !peer.tagged &&
            state.allowed[net.scope]?.contains(peer.id) == true)
    }
    func current(_ header: String?, local: Bool, net: KiwyNetwork, device: KiwyNetwork.Device, now: Date = Date()) -> Session? {
        let prefix = Self.cookieName(local: local) + "="
        guard authorized(device, in: net),
              let pair = header?.split(separator: ";").map({ $0.trimmingCharacters(in: .whitespaces) })
                .first(where: { $0.hasPrefix(prefix) }) else { return nil }
        let hash = Self.digest(String(pair.dropFirst(prefix.count)))
        return state.sessions.first {
            $0.digest == hash && $0.scope == net.scope && $0.device == device.id && $0.expires > now
        }
    }
    func validIDs(now: Date = Date()) -> Set<String> {
        Set(state.sessions.filter { $0.expires > now }.map(\.id))
    }
    mutating func handle(action: String, local: Bool, net: KiwyNetwork, device: KiwyNetwork.Device,
                         current: Session?, payload: [String: Any], browser: String,
                         remoteURL: String?, now: Date = Date()) throws -> HostResponse {
        let scope = net.scope
        var next = state
        let target = payload["id"] as? String ?? ""
        var headers: [String: String] = [:]
        if action == "logout" {
            if let current { next.sessions.removeAll { $0.id == current.id } }
            try save(next, now: now)
            return try .json(["ok": true], extraHeaders: ["Set-Cookie": Self.cookie(local: local, value: "", age: 0)])
        }
        guard authorized(device, in: net) else {
            return .error("En la Mac abre Compartir esta Mac → Vincular dispositivo y autoriza este equipo.", status: 403)
        }
        var active = current
        if action == "login" {
            let remember = payload["remember"] as? Bool == true
            let lifetime = remember ? 30 * 86400 : 12 * 3600
            var bytes = [UInt8](repeating: 0, count: 32)
            guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
                return .error("No se pudo iniciar la sesión.", status: 500)
            }
            let secret = Data(bytes).base64EncodedString()
            let label = ["KiwyAndroid/": "Kiwy Android", "KiwyMac/": "Kiwy macOS", "Edg/": "Edge", "Firefox/": "Firefox", "Chrome/": "Chrome", "Safari/": "Safari"]
            let agent = ["KiwyAndroid/", "KiwyMac/", "Edg/", "Firefox/", "Chrome/", "Safari/"].first(where: { browser.contains($0) })
            let session = Session(id: UUID().uuidString, digest: Self.digest(secret), scope: scope, device: device.id,
                                  browser: label[agent ?? ""] ?? "Navegador", created: now,
                                  expires: now.addingTimeInterval(TimeInterval(lifetime)), remember: remember)
            if let current { next.sessions.removeAll { $0.id == current.id } }
            next.sessions.append(session)
            if next.sessions.count > 128 { next.sessions.removeFirst(next.sessions.count - 128) }
            active = session
            headers["Set-Cookie"] = Self.cookie(local: local, value: secret, age: remember ? lifetime : nil)
        }
        guard let session = active else {
            return try .json(["authenticated": false, "local": local])
        }
        let devices = [net.host] + net.peers
        switch action {
        case "me", "login": break
        case "favorite", "allow":
            guard let peer = devices.first(where: { $0.id == target }),
                  let enabled = payload["enabled"] as? Bool else { return .error("Equipo no disponible.", status: 400) }
            if action == "favorite" {
                if enabled { next.favorites[scope, default: []].insert(target) }
                else { next.favorites[scope]?.remove(target) }
            } else {
                guard local, target != net.host.id, peer.owner == net.host.owner, !peer.tagged else {
                    return .error("Solo desde la Mac para equipos propios.", status: 403)
                }
                if enabled { next.allowed[scope, default: []].insert(target) }
                else {
                    next.allowed[scope]?.remove(target)
                    next.sessions.removeAll { $0.scope == scope && $0.device == target }
                }
            }
        case "revoke":
            guard local, target != session.id else { return .error("Usa Cerrar sesión en este navegador.", status: 403) }
            next.sessions.removeAll { $0.scope == scope && $0.id == target }
        default: return .error("Operación desconocida.", status: 404)
        }
        if action != "me" { try save(next, now: now) }
        let rows: [[String: Any]] = devices.map { peer in
            let mine = peer.owner == net.host.owner && !peer.tagged
            let link = peer.id == net.host.id ? remoteURL : peer.url
            return ["id": peer.id, "name": peer.name, "os": peer.os, "ip": peer.ips.first ?? "",
                    "mine": mine, "online": peer.online, "host": peer.id == net.host.id,
                    "viewer": peer.id == device.id, "url": link ?? "",
                    "favorite": state.favorites[scope]?.contains(peer.id) == true,
                    "allowed": authorized(peer, in: net)]
        }
        let sessions: [[String: Any]] = state.sessions.filter {
            $0.scope == scope && $0.expires > now && (local || $0.id == session.id)
        }.map { record in
            ["id": record.id, "current": record.id == session.id, "browser": record.browser,
             "name": devices.first(where: { $0.id == record.device })?.name ?? "Equipo anterior",
             "expires": record.expires.timeIntervalSince1970, "remember": record.remember]
        }
        return try .json(["authenticated": true, "name": net.name, "login": net.login, "tailnet": net.tailnet,
                          "devices": rows, "sessions": sessions, "local": local, "url": remoteURL ?? ""],
                         extraHeaders: headers)
    }
}
