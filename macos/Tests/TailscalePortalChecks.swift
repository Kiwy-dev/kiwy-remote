// Local fixtures only. No DNS, live tailnet, user account or credentials.
import Foundation

@main enum TailscalePortalChecks {
    static func main() {
        let local=PrivateAddress.parse("mac.tail-test.ts.net")!
        let valid="https://pc.tail-test.ts.net:7443/"
        precondition(TailscalePortal.address(valid,local:local)?.absoluteString==valid+"equipos")
        for invalid in [
            "http://pc.tail-test.ts.net","https://pc.tail-test.ts.net:443",
            "https://person@pc.tail-test.ts.net","https://pc.tail-test.ts.net/?q=a",
            "https://pc.tail-test.ts.net/#token","https://pc.tail-test.ts.net/kiwy/login",
            "https://pc.tail-test.ts.net.example","https://100.64.0.1",
            "https://pc.other-tail.ts.net","https://mac.tail-test.ts.net",
            "https://pc.sub.tail-test.ts.net"
        ] {
            precondition(TailscalePortal.address(invalid,local:local)==nil)
        }
        precondition(TailscalePortal.desktop("macOS") && TailscalePortal.desktop("Windows"))
        precondition(!TailscalePortal.desktop("Android") && !TailscalePortal.desktop(""))
        let portal=Data("<title>Mis equipos · Kiwy Remote</title> /equipos.css /equipos.js".utf8)
        precondition(TailscalePortal.matches(portal))
        precondition(!TailscalePortal.matches(Data("<title>Kiwy Remote</title>".utf8)))
        precondition(!TailscalePortal.matches(Data(repeating:32,count:TailscalePortal.byteLimit)+portal))
        print("PASS · portal privado de la misma red, equipo distinto, tipo de host y contenido limitado")
    }
}
