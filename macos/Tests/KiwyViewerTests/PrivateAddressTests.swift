import Foundation
#if canImport(XCTest)
import XCTest
@testable import KiwyViewer
final class PrivateAddressTests: XCTestCase {
    func testSharingSteps() { verifySharing { XCTAssertTrue($0) } }
    func testNativeOrigin() { verifyOrigins { XCTAssertTrue($0) } }
}
#else
// The standalone Command Line Tools installation has no XCTest framework.
@main enum AddressChecks {
    static func main() {
        verifyOrigins { precondition($0) }
        verifySharing { precondition($0) }
        print("Private address and sharing step checks passed")
    }
}
#endif

private func verifyOrigins(_ check: (Bool) -> Void) {
    for input in [" Pc.Tail123.ts.net ", "pc.tail123.ts.net:7443", "https://pc.tail123.ts.net:7443/equipos"] {
        check(PrivateAddress.parse(input)?.absoluteString == "https://pc.tail123.ts.net:7443")
    }
    for input in ["http://pc.test.ts.net", "https://other.example", "https://x.test.ts.net.example",
                  "https://u@pc.test.ts.net", "pc.test.ts.net:1234", "pc.test.ts.net/#x",
                  "pc.test.ts.net/?x", "localhost", "ts.net", "tail.ts.net", "pc..test.ts.net"] {
        check(PrivateAddress.parse(input) == nil)
    }
}

private func verifySharing(_ check: (Bool) -> Void) {
    check(SharingStep.next(screen:nil,control:nil,connected:true) == .waiting)
    for network in [false,true] {
        for control in [false,true] {
            check(SharingStep.next(screen:false,control:control,connected:network) == .screen)
        }
        check(SharingStep.next(screen:true,control:false,connected:network) == .control)
        check(SharingStep.next(screen:true,control:true,connected:network) == (network ? .ready : .network))
    }
}
