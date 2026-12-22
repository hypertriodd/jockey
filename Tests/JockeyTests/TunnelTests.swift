import XCTest
@testable import Jockey

final class TunnelTests: XCTestCase {
    func testArguments() {
        var l = Tunnel(); l.listenPort = "8080"; l.targetPort = "80"
        XCTAssertEqual(l.arguments,["-L","127.0.0.1:8080:localhost:80"])
        var r = Tunnel(); r.kind = .remote; r.listenPort = "9000"; r.targetPort = "3000"
        XCTAssertEqual(r.arguments,["-R","9000:localhost:3000"])
        var s = Tunnel(); s.kind = .dynamic; s.listenPort = "1080"
        XCTAssertEqual(s.arguments,["-D","127.0.0.1:1080"])
        var v6 = l; v6.targetHost = "::1"
        XCTAssertEqual(v6.arguments,["-L","127.0.0.1:8080:[::1]:80"])
    }
    func testValidation() {
        var low = Tunnel(); low.listenPort = "80"; low.targetPort = "80"
        XCTAssertNotNil(low.problem)
        var flag = Tunnel(); flag.listenPort = "9000"; flag.targetPort = "80"; flag.targetHost = "-oProxyCommand=x"
        XCTAssertNil(flag.arguments)
        var remoteLow = Tunnel(); remoteLow.kind = .remote; remoteLow.listenPort = "80"; remoteLow.targetPort = "80"
        XCTAssertNil(remoteLow.problem)
    }
    func testOldProfilesDecode() throws {
        let old = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","label":"","address":"a","login":"","port":"22","key":"","group":"","favorite":false}"#
        XCTAssertNil(try JSONDecoder().decode(Profile.self,from:Data(old.utf8)).tunnels)
    }
}
