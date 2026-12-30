import Foundation

/// Only public Kiwy macOS releases. Never consume API-provided download URLs.
public struct MacRelease: Equatable, Sendable {
    public enum FeedError: Error {
        case invalidVersion
        case incomplete
    }

    static let asset = "KiwyRemote-macOS-arm64.dmg"
    static let prefix = "macos-v"
    static let repository = "Kiwy-dev/kiwy-remote"
    public let version: String
    let components: [Int]
    public let preview: Bool
    public let sha256: String
    public let page: URL

    private struct Release: Decodable {
        struct Asset: Decodable {
            let name: String
            let digest: String?
            let state: String
        }
        let tag_name: String
        let html_url: String
        let draft: Bool
        let prerelease: Bool
        let assets: [Asset]
    }

    static func parseVersion(_ version: String) -> [Int]? {
        let parts = version.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return nil }
        let numbers = parts.compactMap { Int($0) }
        guard numbers.count == 3, numbers.allSatisfy({$0 >= 0}),
              numbers.map(String.init).joined(separator: ".") == version else { return nil }
        return numbers
    }

    static func parse(_ data: Data) throws -> (latest: MacRelease?, count: Int) {
        let releases = try JSONDecoder().decode([Release].self, from: data)
        var latest: MacRelease?
        for release in releases where !release.draft && release.tag_name.hasPrefix(prefix) {
            let version = String(release.tag_name.dropFirst(prefix.count))
            let page = "https://github.com/\(repository)/releases/tag/\(prefix)\(version)"
            guard let components = parseVersion(version), release.html_url == page, let url = URL(string: page),
                  let dmg = release.assets.first(where: { $0.name == asset && $0.state == "uploaded" }),
                  let digest = dmg.digest, digest.hasPrefix("sha256:"), digest.utf8.count == 71,
                  digest.dropFirst(7).allSatisfy({$0.isASCII && $0.isHexDigit}) else { continue }
            if let latest, !latest.components.lexicographicallyPrecedes(components) { continue }
            latest = MacRelease(version: version, components: components, preview: release.prerelease,
                                sha256: String(digest.dropFirst(7)), page: url)
        }
        return (latest, releases.count)
    }

    public func newer(than installed: String) throws -> Bool {
        guard let current = Self.parseVersion(installed) else { throw FeedError.invalidVersion }
        return current.lexicographicallyPrecedes(components)
    }

    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    public static func fetch() async throws -> MacRelease? {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 20
        let session = URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        return try await latest { page in
            let endpoint = URL(string: "https://api.github.com/repos/\(repository)/releases?per_page=100&page=\(page)")!
            var request = URLRequest(url: endpoint)
            request.setValue("KiwyRemote", forHTTPHeaderField: "User-Agent")
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            let (data, response) = try await session.data(for: request)
            return (data, try nextPage(response, from: endpoint, bytes: data.count))
        }
    }

    static func nextPage(_ response: URLResponse, from endpoint: URL, bytes: Int) throws -> Bool? {
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.url == endpoint, bytes <= 16_777_216 else { throw URLError(.badServerResponse) }
        // Use only the navigation hint. Build every URL from the fixed repository.
        return http.value(forHTTPHeaderField: "Link")?.contains("rel=\"next\"")
    }

    static func latest(load: (Int) async throws -> (Data, Bool?)) async throws -> MacRelease? {
        var latest: MacRelease?
        // Limit the work per manual check even if pagination never terminates.
        for page in 1...10 {
            try Task.checkCancellation()
            let (data, hasNext) = try await load(page)
            let result = try parse(data)
            if let candidate = result.latest, latest?.components.lexicographicallyPrecedes(candidate.components) ?? true {
                latest = candidate
            }
            if !(hasNext ?? (result.count == 100)) { return latest }
        }
        throw FeedError.incomplete
    }
}
