import XCTest
@testable import Jockey

final class HostSectionTests: XCTestCase {
    func testGroups() {
        let profiles = ["Prod"," Lab ","","Prod"].map { Profile(group:$0) }
        let sections = HostSection.grouped(profiles)
        XCTAssertEqual(sections.map { $0.id },["Lab","Prod",""])
        XCTAssertEqual(sections[1].hosts,[profiles[0],profiles[3]])
        XCTAssertTrue(HostSection.grouped([]).isEmpty)
    }
}
