import Foundation
import Security

enum InputServiceTrust {
    static func hostRequirement(app: URL) -> SecRequirement? {
        var process: SecCode?
        var executable: SecStaticCode?
        var host: SecStaticCode?
        guard SecCodeCopySelf([], &process) == errSecSuccess, let process,
              SecCodeCopyStaticCode(process, [], &executable) == errSecSuccess, let executable,
              SecStaticCodeCreateWithPath(app as CFURL, [], &host) == errSecSuccess, let host
            else { return nil }
        return pairedRequirement(host:host, executable:executable)
    }

    static func pairedRequirement(host:SecStaticCode, executable:SecStaticCode) -> SecRequirement? {
        func signer(_ code:SecStaticCode, identifier:String) -> Data? {
            var result:CFDictionary?
            guard SecStaticCodeCheckValidity(code, [], nil) == errSecSuccess,
                  SecCodeCopySigningInformation(code, SecCSFlags(rawValue:kSecCSSigningInformation), &result) == errSecSuccess,
                  let info=result as? [String:Any],
                  info[kSecCodeInfoIdentifier as String] as? String == identifier,
                  let chain=info[kSecCodeInfoCertificates as String] as? [SecCertificate],
                  let leaf=chain.first else {return nil}
            return SecCertificateCopyData(leaf) as Data
        }
        var requirement:SecRequirement?
        guard let own=signer(executable, identifier:"dev.kiwy.remote.input"),
              let app=signer(host, identifier:"dev.kiwy.remote"), app == own,
              SecCodeCopyDesignatedRequirement(host, [], &requirement) == errSecSuccess
            else {return nil}
        return requirement
    }
}
