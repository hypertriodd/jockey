import XCTest
@testable import Jockey

final class CredentialTests: XCTestCase {
    func testCredentialScope() {
        var h = Profile(address:"dev.example",login:"dev")
        let original = Credential(host:h).account
        h.label = "Renamed"
        XCTAssertEqual(original,Credential(host:h).account)
        h.address = "other.example"
        XCTAssertNotEqual(original,Credential(host:h).account)
        h.address = "dev.example"
        h.login = "other"
        XCTAssertNotEqual(original,Credential(host:h).account)
    }
}
