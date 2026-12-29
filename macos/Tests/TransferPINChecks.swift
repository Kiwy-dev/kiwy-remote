// swiftc -parse-as-library Viewer/TransferPIN.swift Tests/TransferPINChecks.swift -o /tmp/transfer-pin-checks
import Darwin
import Foundation

@main enum TransferPINChecks {
    private static func expect(_ result: TransferPIN.Result, _ expected: TransferPIN.Result,
                               line: UInt = #line) {
        precondition(result == expected, "Unexpected PIN result at line \(line)")
    }

    @MainActor static func main() async throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? files.removeItem(at: root) }
        let url = root.appendingPathComponent("TransferPIN.json")
        let old = "0" + String(Int.random(in: 10000...99999))
        let new = String(Int.random(in: 100000000000...999999999999))
        let incorrect = String(Int.random(in: 1000000...9999999))
        let pin = TransferPIN(url: url)
        precondition(!pin.configured)
        expect(await pin.verify(old), .missing)
        for malformed in ["", "12345", "1234567890123", " 123456", "123456\n", "12345a", "１２３４５６", "١٢٣٤٥٦"] {
            precondition(!TransferPIN.isValid(malformed))
            expect(await pin.set(malformed, current: ""), .failed)
        }
        precondition(!files.fileExists(atPath: url.path))
        expect(await pin.set(old, current: ""), .valid)
        precondition(pin.configured && TransferPIN(url: url).configured)

        func read() throws -> [String: Any] {
            let attributes = try files.attributesOfItem(atPath: url.path)
            precondition(attributes[.posixPermissions] as? Int == 0o600)
            let data = try Data(contentsOf: url)
            let object = try JSONSerialization.jsonObject(with: data) as! [String: Any]
            precondition(Set(object.keys) == ["version", "rounds", "salt", "verifier", "failures"])
            precondition(object["version"] as? Int == 1 && object["rounds"] as? Int == 600_000)
            for key in ["verifier", "salt"] {
                precondition(Data(base64Encoded: object[key] as! String)?.count == 32)
            }
            return object
        }
        func rewrite(_ fields: [String: Any]) throws {
            try JSONSerialization.data(withJSONObject: fields).write(to: url)
            try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        }

        let first = try read()
        expect(await pin.verify(old), .valid)
        expect(await pin.set(new, current: ""), .wrong)
        expect(await pin.set(new, current: incorrect), .wrong)
        expect(await TransferPIN(url: url).verify(old), .valid)
        expect(await pin.set(old, current: old), .valid)
        let fresh = try read()
        precondition(fresh["salt"] as! String != first["salt"] as! String)
        precondition(fresh["verifier"] as! String != first["verifier"] as! String)
        expect(await pin.set(new, current: old), .valid)
        expect(await pin.verify(old), .wrong)
        expect(await pin.verify(new), .valid)
        let reset = try read()
        precondition((reset["failures"] as! [Double]).isEmpty)
        print("PASS · PIN format, private verifier, salt rotation, current PIN and replacement")

        let other = TransferPIN(url: url)
        let attempts = await withTaskGroup(of: TransferPIN.Result.self) { group in
            for i in 0..<10 {
                let client = i.isMultiple(of: 2) ? pin : other
                group.addTask { await client.verify(incorrect) }
            }
            var results: [TransferPIN.Result] = []
            for await result in group { results.append(result) }
            return results
        }
        precondition(attempts.filter { $0 == .wrong }.count == 4)
        precondition(attempts.filter { $0 == .locked }.count == 6)
        expect(await TransferPIN(url: url).verify(new), .locked)
        expect(await pin.set(old, current: new), .locked)
        var persisted = try read()
        precondition((persisted["failures"] as! [Double]).count == 5)
        // Simulate expiry without sleeping or changing the computer's clock.
        persisted["failures"] = Array(repeating: Date().timeIntervalSince1970 - 301, count: 5)
        try rewrite(persisted)
        expect(await other.verify(incorrect), .wrong)
        expect(await other.verify(new), .valid)
        print("PASS · serialized concurrent attempts, persistent lock across clients and expiry")

        let link = root.appendingPathComponent("link")
        try files.createSymbolicLink(at: link, withDestinationURL: url)
        expect(await TransferPIN(url: link).verify(new), .failed)
        expect(await TransferPIN(url: link).set(old, current: new), .failed)
        try files.removeItem(at: link)
        try files.linkItem(at: url, to: link)
        expect(await pin.verify(new), .failed)
        try files.removeItem(at: link)
        try files.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)
        expect(await pin.verify(new), .failed)
        try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        expect(await pin.verify(new), .valid)
        var corrupt = try read()
        corrupt["rounds"] = 1
        try rewrite(corrupt)
        expect(await pin.verify(new), .failed)
        try rewrite([:])
        expect(await pin.set(old, current: ""), .failed)
        let remaining = try files.contentsOfDirectory(atPath: root.path)
        precondition(remaining == [url.lastPathComponent])
        print("PASS · unsafe links, loose permissions and corrupt records fail closed")
    }
}
