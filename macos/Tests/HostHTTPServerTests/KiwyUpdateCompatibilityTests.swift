import Foundation
import XCTest
@testable import TailRemote

final class KiwyUpdateCompatibilityTests: XCTestCase {
    // Test the host dispatcher without opening a port, starting a session or contacting GitHub.
    @MainActor
    func testManualUpdatesOnly() async throws {
        let host = HostController()
        func request(_ action: String, local: Bool) -> HostRequest {
            HostRequest(method: "POST", path: "/api/update/" + action, body: Data(),
                        local: local, direct: false, directToken: nil, clientIP: nil,
                        hostHeader: local ? "127.0.0.1:17581" : "desktop.example.ts.net")
        }
        let local = await host.handle(request("check", local: true))
        XCTAssertEqual(local.status, 200)
        let result = try XCTUnwrap(JSONSerialization.jsonObject(with: local.body) as? [String: Any])
        XCTAssertEqual(result["ok"] as? Bool, false)
        XCTAssertFalse(try XCTUnwrap(result["error"] as? String).isEmpty)
        let update = try XCTUnwrap(result["update"] as? [String: String])
        XCTAssertEqual(Set(update.keys), ["current", "state"])
        XCTAssertEqual(update["state"], "idle")
        XCTAssertFalse(try XCTUnwrap(update["current"]).isEmpty)

        let remote = await host.handle(request("check", local: false))
        XCTAssertEqual(remote.status, 403)
        for isLocal in [true, false] {
            let install = await host.handle(request("install", local: isLocal))
            XCTAssertEqual(install.status, 409)
        }
    }
}
