import Foundation

enum PrivateAddress {
    // Discard the web path and keep a canonical origin for native API requests.
    static func parse(_ input: String) -> URL? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let address = text.contains("://") ? text : "https://" + text
        guard let parts = URLComponents(string: address),
              parts.scheme?.lowercased() == "https",
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              parts.port == nil || parts.port == 7443,
              let host = parts.host?.lowercased(), host.count <= 253,
              host.range(of: #"^(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.){2,}ts\.net$"#,
                         options: .regularExpression) != nil else { return nil }
        return URL(string: "https://\(host):7443")
    }
}
