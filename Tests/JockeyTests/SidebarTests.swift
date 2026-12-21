import XCTest
@testable import Jockey

final class SidebarTests: XCTestCase {
    func testLimits() {
        XCTAssertEqual(SidebarLayout.width(270,window:830),270)
        XCTAssertEqual(SidebarLayout.width(10,window:1100),224)
        XCTAssertEqual(SidebarLayout.width(600,window:1100),440)
        XCTAssertEqual(SidebarLayout.width(440,window:830),274)
        XCTAssertEqual(SidebarLayout.width(390,window:1080),390)
    }
}
