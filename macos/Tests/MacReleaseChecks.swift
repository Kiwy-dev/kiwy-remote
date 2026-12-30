import CryptoKit
import Foundation

@main enum MacReleaseChecks {
    static func main() async throws {
        func item(_ tag:String, digest:String? = "sha256:" + String(repeating:"ab", count:32),
                  asset:String = MacRelease.asset, size:Int=1, draft:Bool=false, state:String="uploaded",
                  origin:String="https://github.com/Kiwy-dev/kiwy-remote") -> [String:Any] {
            ["tag_name":tag, "draft":draft, "prerelease":true, "html_url":origin+"/releases/tag/"+tag,
             "assets":[["name":asset, "size":size, "state":state, "digest":digest as Any]]]
        }
        let invalid = [item("macos-v1.1.0",size:0), item("v9.9.9"), item("macos-v1.0.0",draft:true), item("macos-v2.0.0",digest:nil),
                       item("macos-v3.0.0",digest:"sha256:00"), item("macos-v4.0.0",asset:"other.dmg"),
                       item("macos-v5.0.0",state:"open"), item("macos-v6.0.0",origin:"https://example.com"),
                       item("macos-v7.0.0/other"), item("macos-v8.0.0",digest:"sha256:"+String(repeating:"x",count:64))]
        let rejected = try MacRelease.parse(JSONSerialization.data(withJSONObject:invalid))
        precondition(rejected.latest == nil)
        let fixture = invalid + [item("macos-v0.8.1"),item("macos-v0.10.0"),item("macos-v0.9.9")]
        let result = try MacRelease.parse(JSONSerialization.data(withJSONObject:fixture))
        let latest = result.latest!
        precondition(result.count == fixture.count && latest.version == "0.10.0" && latest.preview)
        precondition(latest.page.absoluteString == "https://github.com/Kiwy-dev/kiwy-remote/releases/tag/macos-v0.10.0")
        let newer = try latest.newer(than:"0.8.1"), same = try latest.newer(than:"0.10.0"), older = try latest.newer(than:"1.0.0")
        precondition(newer && !same && !older && (try? latest.newer(than:"unknown")) == nil)
        precondition((try? MacRelease.parse(Data("{}".utf8))) == nil)
        // A full last page, or a Mac update after 500 releases across all platforms.
        let full = try JSONSerialization.data(withJSONObject: Array(repeating:item("android-v1.0.0"),count:100))
        let previous = try JSONSerialization.data(withJSONObject: Array(repeating:item("macos-v0.8.5"),count:100))
        let current = try JSONSerialization.data(withJSONObject: [item("macos-v0.8.6")])
        var calls = 0
        let sixth = try await MacRelease.latest { page in
            calls += 1
            return (page == 6 ? current : (page == 1 ? previous : full), page < 6)
        }
        precondition(calls == 6 && sixth?.version == "0.8.6")
        let fifth = try await MacRelease.latest { page in
            precondition(page <= 5)
            return (page == 5 ? previous : full, page < 5)
        }
        precondition(fifth?.version == "0.8.5")
        do {
            _ = try await MacRelease.latest { _ in (previous, true) }
            preconditionFailure("A truncated listing cannot confirm the latest version")
        } catch MacRelease.FeedError.incomplete {}
        for value in ["dev", "0.8", "1.02.3", "-1.0.0", "0.8.5-preview", ""] {
            do {
                _ = try latest.newer(than:value)
                preconditionFailure("Invalid installed version")
            } catch MacRelease.FeedError.invalidVersion {}
        }
        let endpoint = URL(string: "https://example.org/releases")!
        func response(_ code: Int, _ link: String? = nil) -> HTTPURLResponse {
            HTTPURLResponse(url: endpoint, statusCode: code, httpVersion: nil,
                            headerFields: link.map { ["Link": $0] })!
        }
        let next = try MacRelease.nextPage(response(200,"<https://example.org/2>; rel=\"next\""),
                                            from:endpoint, bytes:16_777_216)
        let last = try MacRelease.nextPage(response(200,"<https://example.org/1>; rel=\"prev\""),
                                            from:endpoint, bytes:1)
        let unknown = try MacRelease.nextPage(response(200), from:endpoint, bytes:1)
        precondition(next == true && last == false && unknown == nil)
        for (http, expected, size) in [(response(302),endpoint,1), (response(500),endpoint,1),
                                       (response(200),endpoint,16_777_217),
                                       (response(200),endpoint.appendingPathComponent("other"),1)] {
            do {
                _ = try MacRelease.nextPage(http, from:expected, bytes:size)
                preconditionFailure("Rejected response was accepted")
            } catch let error as URLError { precondition(error.code == .badServerResponse) }
        }
        var stable = item("macos-v1.0.0")
        stable["prerelease"] = false
        let end = try JSONSerialization.data(withJSONObject:[stable])
        let noHeaders = try await MacRelease.latest { page in
            precondition(page <= 10)
            return (page == 10 ? end : full, nil)
        }
        precondition(noHeaders?.version == "1.0.0" && noHeaders?.preview == false)
        precondition(noHeaders?.sha256 == String(repeating:"ab",count:32))
        let cancelled = Task {
            try await MacRelease.latest { _ in
                withUnsafeCurrentTask { $0?.cancel() }
                return (full, true)
            }
        }
        do {
            _ = try await cancelled.value
            preconditionFailure("Cancelled check must stop")
        } catch is CancellationError {}
        try await checkDownloads(item: { digest, size in
            item("macos-v0.8.6", digest: digest, size: size)
        })
        print("Kiwy macOS release fixtures passed")
    }

    private static func checkDownloads(item: (String, Int) -> [String:Any]) async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("download.dmg")
        var bytes = Data(repeating: 88, count: 1_048_579)
        let digest = SHA256.hash(data: bytes).map { String(format: "%02X", $0) }.joined()
        let json = try JSONSerialization.data(withJSONObject: [item("sha256:" + digest, bytes.count)])
        let release = try MacRelease.parse(json).latest!
        try bytes.write(to: url)
        let matches = try await release.matchesDownload(at: url)
        precondition(matches)
        let link = dir.appendingPathComponent("link.dmg")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: url)
        let acceptsLink = try await release.matchesDownload(at: link)
        precondition(!acceptsLink)
        bytes[bytes.count - 1] ^= 1
        try bytes.write(to: url)
        let changed = try await release.matchesDownload(at: url)
        precondition(!changed)
        try bytes.dropLast().write(to: url)
        let short = try await release.matchesDownload(at: url)
        precondition(!short)
        print("PASS · comprobación local del DMG por bloques, archivo incompleto, alterado y enlace")
    }
}
