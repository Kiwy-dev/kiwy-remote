import Foundation
import Security

struct VolatileIdentity:QuickCredential {
    private let value:String
    init()throws {value=try QuickIdentity.generate()}
    func loadOrCreate(origin:String)throws->String {value}
    func rotate(origin:String,expectedTag:String)throws->String {throw QuickDeviceCredential.Issue.unavailable}
    func forget(origin:String)throws{}
}

// Test executable only. Restrict a supplied certificate to the single loopback
// fixture endpoint. This doesn't install anything or change system trust.
final class QuickLocalPolicy:QuickPolicy,@unchecked Sendable {
    func urlSession(_ session:URLSession,didReceive challenge:URLAuthenticationChallenge,
                    completionHandler:@escaping(URLSession.AuthChallengeDisposition,URLCredential?)->Void){
        let space=challenge.protectionSpace
        guard space.host=="localhost",space.port==18765,space.authenticationMethod==NSURLAuthenticationMethodServerTrust else{
            completionHandler(.performDefaultHandling,nil);return
        }
        let path=ProcessInfo.processInfo.environment["KIWY_TEST_CERT"] ?? "./quick/local.pem"
        guard let pem=try? String(contentsOfFile:path,encoding:.utf8),
              let bytes=Data(base64Encoded:pem.split(whereSeparator:\.isNewline).filter{!$0.hasPrefix("-----")}.joined()),
              let certificate=SecCertificateCreateWithData(nil,bytes as CFData),
              let trust=space.serverTrust,let leaf=(SecTrustCopyCertificateChain(trust) as? [SecCertificate])?.first,
              SecCertificateCopyData(leaf) as Data==bytes,
              SecTrustSetAnchorCertificates(trust,[certificate] as CFArray)==errSecSuccess,
              SecTrustSetAnchorCertificatesOnly(trust,true)==errSecSuccess,
              SecTrustEvaluateWithError(trust,nil) else{completionHandler(.cancelAuthenticationChallenge,nil);return}
        completionHandler(.useCredential,URLCredential(trust:trust))
    }
}
