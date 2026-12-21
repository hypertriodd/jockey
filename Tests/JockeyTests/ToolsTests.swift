import XCTest
@testable import Jockey

final class ToolsTests: XCTestCase {
    func testOneLine() {
        XCTAssertTrue(CommandLineCheck.valid("uptime"))
        for value in ["","  ","a\nb","a\rb","a\tb","a\u{1b}",String(repeating:"x",count:1025)] {
            XCTAssertFalse(CommandLineCheck.valid(value))
        }
    }
}
