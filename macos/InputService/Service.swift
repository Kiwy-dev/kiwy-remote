import AppKit
import Darwin
import Security

enum PrivilegedInputDaemon {
    static func run() -> Never {
        guard geteuid() == 0, getppid() == 1, trustedPeerRequirement != nil else {
            NSLog("Kiwy Remote: servicio no registrado o firma no válida")
            exit(EX_CONFIG)
        }
        signal(SIGPIPE, SIG_IGN)
        let dir = PrivilegedDaemonService.socketDirectory
        mkdir(dir, 0o755)
        chmod(dir, 0o755)
        let path = PrivilegedDaemonService.socketPath
        unlink(path)

        let serverFD = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard serverFD >= 0 else {
            NSLog("Kiwy Remote daemon: socket() failed (%d)", errno)
            exit(1)
        }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
        _ = withUnsafeMutablePointer(to: &addr.sun_path.0) { ptr in
            path.withCString { cstr in
                strncpy(ptr, cstr, maxLen - 1)
            }
        }
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(serverFD, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bound == 0, Darwin.listen(serverFD, 4) == 0 else {
            NSLog("Kiwy Remote daemon: bind/listen failed (%d)", errno)
            Darwin.close(serverFD)
            exit(1)
        }
        chmod(path, 0o666)
        NSLog("Kiwy Remote daemon: listening on %@", path)

        let acceptQueue = DispatchQueue(label: "dev.kiwy.remote.input.accept", qos: .userInteractive)
        let clientQueue = DispatchQueue(label: "dev.kiwy.remote.input.client", qos: .userInteractive, attributes: .concurrent)
        acceptQueue.async {
            while true {
                let clientFD = Darwin.accept(serverFD, nil, nil)
                guard clientFD >= 0 else { continue }
                guard isTrustedTailRemotePeer(clientFD) else {
                    Darwin.close(clientFD)
                    continue
                }
                // Acknowledge a verified client without posting any input events.
                var ready: UInt8 = 1
                guard Darwin.write(clientFD, &ready, 1) == 1 else {
                    Darwin.close(clientFD)
                    continue
                }
                clientQueue.async {
                    handleClient(clientFD)
                }
            }
        }
        RunLoop.main.run()
        exit(0)
    }

    // Pin the host's designated requirement only after validating the parent
    // bundle, its identifier and its signing certificate against this executable.
    private static let trustedPeerRequirement: SecRequirement? = {
        guard let path = Bundle.main.executableURL else { return nil }
        let parent = path.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return InputServiceTrust.hostRequirement(app: parent)
    }()

    /// Ensures only a validly signed Kiwy Remote process matching the parent app requirement can submit HID events.
    private static func isTrustedTailRemotePeer(_ fd: Int32) -> Bool {
        guard let requirement = trustedPeerRequirement else { return false }
        var token = audit_token_t()
        var len = socklen_t(MemoryLayout<audit_token_t>.size)
        guard getsockopt(fd, SOL_LOCAL, LOCAL_PEERTOKEN, &token, &len) == 0,
              len == socklen_t(MemoryLayout<audit_token_t>.size) else { return false }
        let tokenData = withUnsafeBytes(of: &token) { Data($0) }
        var peerCode: SecCode?
        let attrs = [kSecGuestAttributeAudit: tokenData] as CFDictionary
        guard SecCodeCopyGuestWithAttributes(nil, attrs, [], &peerCode) == errSecSuccess,
              let peerCode else { return false }
        return SecCodeCheckValidity(peerCode, [], requirement) == errSecSuccess
    }

    private static func handleClient(_ fd: Int32) {
        defer { Darwin.close(fd) }
        var buffer = Data()
        let maxBufferBytes = 64 * 1024
        var chunk = [UInt8](repeating: 0, count: 4096)
        var sessions: [String: PlatformInputSession] = [:]

        while true {
            let n = Darwin.read(fd, &chunk, chunk.count)
            if n <= 0 { break }
            if buffer.count + n > maxBufferBytes {
                NSLog("Kiwy Remote daemon: client exceeded max line buffer (%d bytes)", maxBufferBytes)
                break
            }
            buffer.append(chunk, count: n)
            while let newline = buffer.firstIndex(of: 0x0A) {
                let line = buffer.prefix(upTo: newline)
                buffer.removeSubrange(...newline)
                guard !line.isEmpty,
                      let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else {
                    continue
                }
                if (obj["action"] as? String) == "release",
                   let sessionKey = obj["session"] as? String, !sessionKey.isEmpty {
                    DispatchQueue.main.sync {
                        if let session = sessions.removeValue(forKey: sessionKey) {
                            session.releaseHeld()
                        }
                    }
                    continue
                }
                guard let rawDisplay = obj["display"] as? NSNumber else {
                    continue
                }
                let payloadData: Data
                if let b64 = obj["payloadB64"] as? String, let decoded = Data(base64Encoded: b64) {
                    payloadData = decoded
                } else if let payloadObj = obj["payload"],
                          let jsonData = try? JSONSerialization.data(withJSONObject: payloadObj) {
                    payloadData = jsonData
                } else {
                    continue
                }
                let displayID = CGDirectDisplayID(rawDisplay.uint32Value)
                let sessionKey = (obj["session"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "display-\(displayID)"
                DispatchQueue.main.sync {
                    PlatformPower.wakeDisplay()
                    let session = sessions[sessionKey] ?? {
                        let created = PlatformInputSession(display: displayID)
                        sessions[sessionKey] = created
                        return created
                    }()
                    session.handleDirect(payloadData)
                }
            }
        }
        DispatchQueue.main.sync {
            for session in sessions.values { session.releaseHeld() }
            sessions.removeAll()
        }
    }
}
