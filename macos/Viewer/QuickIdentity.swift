import Foundation
import Security

enum QuickIdentity {
    // Suggested URL only. Opening this pane never activates the network.
    static let defaultOrigin="https://kiwy-remote-quick.kiwystudio.workers.dev"
    static func origin(_ text:String)->String? {
        let value=text.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
        guard value.utf8.count<300,value.range(of:#"^https://[a-z0-9.-]+(?::[0-9]{1,5})?/?\z"#,options:.regularExpression) != nil,
              var parts=URLComponents(string:value),let host=parts.host,!host.isEmpty,
              host.split(separator:".",omittingEmptySubsequences:false).allSatisfy({!$0.isEmpty && $0.count<=63 && !$0.hasPrefix("-") && !$0.hasSuffix("-")}),
              (1...65535).contains(parts.port ?? 443) else{return nil}
        if parts.port==443 {parts.port=nil}
        parts.path=""
        return parts.url?.absoluteString
    }
    static func tag(_ key:String)->String {DirectCode.sha(Data(("kiwy-quick-v2:"+key).utf8))}
    static func number(_ tag:String)->String? {
        guard DirectFile.validSHA(tag),let n=UInt64(tag.prefix(12),radix:16) else{return nil}
        return String(format:"%012llu",n % 1_000_000_000_000)
    }
    static func validName(_ name:String)->Bool {
        (1...48).contains(name.utf16.count) && name==name.trimmingCharacters(in:.whitespacesAndNewlines) &&
        name.range(of:#"[\p{Cc}\p{Cf}]"#,options:.regularExpression)==nil
    }
    static func generate()throws->String {
        var bytes=[UInt8](repeating:0,count:32)
        guard SecRandomCopyBytes(kSecRandomDefault,bytes.count,&bytes)==errSecSuccess else{throw CocoaError(.fileReadUnknown)}
        return bytes.map{String(format:"%02x",$0)}.joined()
    }
}

struct QuickPeer:Codable,Equatable {
    let id:String,name:String,platform:String,tag:String
    var valid:Bool {
        QuickIdentity.number(tag)==id && QuickIdentity.validName(name) && ["macos","windows","android"].contains(platform)
    }
}

/// Local-only, service-specific Keychain item. Never persisted by test peers.
protocol QuickCredential {
    func loadOrCreate(origin:String)throws->String
    func forget(origin:String)throws
}
struct QuickKeychain:QuickCredential {
    private func query(_ origin:String)->[String:Any] {
        [kSecClass as String:kSecClassGenericPassword,
         kSecAttrService as String:"dev.kiwy.remote.quick.v2",
         kSecAttrAccount as String:origin,
         kSecAttrSynchronizable as String:false]
    }
    func loadOrCreate(origin:String)throws->String {
        var request=query(origin)
        request[kSecReturnData as String]=true
        request[kSecMatchLimit as String]=kSecMatchLimitOne
        var result:CFTypeRef?
        let status=SecItemCopyMatching(request as CFDictionary,&result)
        if status==errSecSuccess,let bytes=result as? Data,let secret=String(data:bytes,encoding:.utf8),DirectFile.validSHA(secret){return secret}
        guard status==errSecItemNotFound else{throw CocoaError(.fileReadNoPermission)}
        var item=query(origin)
        let secret=try QuickIdentity.generate()
        item[kSecAttrAccessible as String]=kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        item[kSecValueData as String]=Data(secret.utf8)
        guard SecItemAdd(item as CFDictionary,nil)==errSecSuccess else{throw CocoaError(.fileWriteNoPermission)}
        return secret
    }
    func forget(origin:String)throws {
        let status=SecItemDelete(query(origin) as CFDictionary)
        guard status==errSecSuccess || status==errSecItemNotFound else{throw CocoaError(.fileWriteNoPermission)}
    }
}
