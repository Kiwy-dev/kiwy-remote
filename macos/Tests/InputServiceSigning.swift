import Foundation
import Security

// Run with the packaged app. This test never launches or registers the service.
@main enum InputServiceSigning {
    static func code(_ path: URL) -> SecStaticCode {
        var code:SecStaticCode?
        precondition(SecStaticCodeCreateWithPath(path as CFURL, [], &code) == errSecSuccess)
        return code!
    }

    static func main() throws {
        let app=URL(fileURLWithPath:CommandLine.arguments[1], isDirectory:true)
        let plist=app.appendingPathComponent("Contents/Library/LaunchDaemons/dev.kiwy.remote.input.plist")
        let info=try PropertyListSerialization.propertyList(from:Data(contentsOf:plist),format:nil) as! [String:Any]
        let relative="Contents/MacOS/dev.kiwy.remote.input"
        precondition(info["BundleProgram"] as? String == relative)
        precondition(info["Label"] as? String == "dev.kiwy.remote.input")
        let host=code(app), helper=code(app.appendingPathComponent(relative))
        guard let requirement=InputServiceTrust.pairedRequirement(host:host,executable:helper)
            else {fatalError("App and helper did not pass identifier and certificate validation")}
        precondition(SecStaticCodeCheckValidity(host, [], requirement) == errSecSuccess)
        precondition(SecStaticCodeCheckValidity(helper, [], requirement) != errSecSuccess)
        precondition(InputServiceTrust.pairedRequirement(host:helper,executable:helper) == nil)
        precondition(InputServiceTrust.pairedRequirement(host:host,executable:host) == nil)
        precondition(InputServiceTrust.pairedRequirement(host:code(URL(fileURLWithPath:"/usr/bin/true")),executable:helper) == nil)
        print("Paired signatures, service metadata and rejection checks passed")

        // Optional post-install check, without registering the service or sending input.
        if CommandLine.arguments.count == 3 {
            guard let pid = Int32(CommandLine.arguments[2]), pid > 0 else { fatalError("Expected a host PID") }
            func accepts(_ processID: Int32) -> Bool {
                var guest: SecCode?
                let attributes = [kSecGuestAttributePid: NSNumber(value: processID)] as CFDictionary
                guard SecCodeCopyGuestWithAttributes(nil, attributes, [], &guest) == errSecSuccess,
                      let guest else { return false }
                return SecCodeCheckValidity(guest, [], requirement) == errSecSuccess
            }
            precondition(accepts(pid), "Running app does not satisfy the signed host requirement")
            precondition(!accepts(getpid()), "Unexpected match for the test process")
            print("Running host matched and test process was rejected")
        }
    }
}
