import Combine
import CommonCrypto
import Darwin
import Foundation
import Security

/// One verifier for this host. The remote peer never supplies the storage path.
@MainActor final class TransferPIN: ObservableObject {
    enum Result: Equatable, Sendable { case valid, wrong, locked, missing, failed }

    static let shared = TransferPIN()
    @Published private(set) var configured: Bool
    private let url: URL

    init(url: URL = URL.applicationSupportDirectory.appending(path: "Kiwy Remote/TransferPIN.json")) {
        self.url = url
        configured = FileManager.default.fileExists(atPath: url.path)
    }

    nonisolated static func isValid(_ pin: String) -> Bool {
        (6...12).contains(pin.utf8.count) && pin.utf8.allSatisfy { (48...57).contains($0) }
    }

    func verify(_ pin: String) async -> Result {
        await check(pin, replacement: nil)
    }

    func set(_ newPIN: String, current: String) async -> Result {
        guard Self.isValid(newPIN) else { return .failed }
        return await check(current, replacement: newPIN)
    }

    private func check(_ candidate: String, replacement: String?) async -> Result {
        let result = await TransferPINStore.shared.check(url, candidate: candidate, replacement: replacement)
        if result != .failed { configured = result != .missing }
        return result
    }
}

// No suspension points inside the read/check/write transaction. All clients
// share the same attempt budget, including a local change of PIN.
private actor TransferPINStore {
    typealias Result = TransferPIN.Result
    static let shared = TransferPINStore()
    private enum Issue: Error { case unavailable }

    private struct Record: Codable {
        let version: Int
        let rounds: UInt32
        let salt: Data
        let verifier: Data
        var failures: [TimeInterval]
    }

    private let rounds: UInt32 = 600_000
    private let length = 32
    private let window: TimeInterval = 300
    private let limit = 5

    func check(_ url: URL, candidate: String, replacement: String?) -> Result {
        do {
            let folder = url.deletingLastPathComponent()
            let name = url.lastPathComponent
            guard url.isFileURL, !name.isEmpty, ![".", "..", "/"].contains(name) else { return .failed }
            if replacement != nil {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                        attributes: [.posixPermissions: 0o700])
            }
            let dir = open(folder.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
            guard dir >= 0 else { return errno == ENOENT && replacement == nil ? .missing : .failed }
            defer { close(dir) }
            // Lock the directory across launches. The file inode changes on every atomic rename.
            var info = stat()
            guard fstat(dir, &info) == 0, info.st_uid == geteuid(), info.st_mode & 0o022 == 0,
                  flock(dir, LOCK_EX | LOCK_NB) == 0 else { return .failed }

            if var record = try load(dir, name) {
                let now = Date().timeIntervalSince1970
                if record.failures.count == limit, let last = record.failures.last,
                   now - last < window { return .locked }
                record.failures.removeAll { now - $0 >= window }
                guard try matches(candidate, record) else {
                    record.failures.append(now)
                    try save(record, dir, name)
                    return record.failures.count >= limit ? .locked : .wrong
                }
                if replacement == nil {
                    if !record.failures.isEmpty {
                        record.failures = []
                        try save(record, dir, name)
                    }
                    return .valid
                }
            }
            guard let replacement else { return .missing }
            var salt = [UInt8](repeating: 0, count: length)
            guard SecRandomCopyBytes(kSecRandomDefault, length, &salt) == errSecSuccess else { return .failed }
            let bytes = Data(salt)
            let record = Record(version: 1, rounds: rounds, salt: bytes,
                                verifier: try derive(replacement, salt: bytes), failures: [])
            try save(record, dir, name)
            return .valid
        } catch { return .failed }
    }

    private func derive(_ pin: String, salt: Data) throws -> Data {
        var output = [UInt8](repeating: 0, count: length)
        defer { output.resetBytes(in: output.indices) }
        let status = pin.withCString { password in
            salt.withUnsafeBytes { bytes in
                CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), password, pin.utf8.count,
                                     bytes.bindMemory(to: UInt8.self).baseAddress, salt.count,
                                     CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), rounds, &output, length)
            }
        }
        guard status == kCCSuccess else { throw Issue.unavailable }
        return Data(output)
    }

    private func matches(_ pin: String, _ record: Record) throws -> Bool {
        guard TransferPIN.isValid(pin) else { return false }
        var result = try derive(pin, salt: record.salt)
        defer { result.resetBytes(in: result.indices) }
        return result.withUnsafeBytes { actual in
            record.verifier.withUnsafeBytes { expected in
                timingsafe_bcmp(actual.baseAddress!, expected.baseAddress!, length) == 0
            }
        }
    }

    private func load(_ dir: Int32, _ name: String) throws -> Record? {
        let fd = openat(dir, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        if fd < 0 && errno == ENOENT { return nil }
        guard fd >= 0 else { throw Issue.unavailable }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == geteuid(),
              info.st_nlink == 1, info.st_mode & 0o777 == 0o600, (1...4096).contains(info.st_size),
              let data = try file.read(upToCount: 4097), data.count == info.st_size else { throw Issue.unavailable }
        let record = try JSONDecoder().decode(Record.self, from: data)
        guard record.version == 1, record.rounds == rounds, record.salt.count == length,
              record.verifier.count == length, record.failures.count <= limit,
              record.failures.allSatisfy({ $0.isFinite && $0 >= 0 }) else { throw Issue.unavailable }
        return record
    }

    private func save(_ record: Record, _ dir: Int32, _ name: String) throws {
        let temporary = "." + UUID().uuidString
        let fd = openat(dir, temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw Issue.unavailable }
        defer { unlinkat(dir, temporary, 0) }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        guard fchmod(fd, 0o600) == 0 else { throw Issue.unavailable }
        try file.write(contentsOf: JSONEncoder().encode(record))
        try file.synchronize()
        try file.close()
        guard renameat(dir, temporary, dir, name) == 0 else { throw Issue.unavailable }
    }
}
