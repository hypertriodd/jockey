import XCTest
import AppKit
@testable import Jockey

@MainActor
final class ScrollWheelTests: XCTestCase {
    func testTargetFollowsTheRunningProgram() {
        let view = SessionTerminal(frame:NSRect(x:0,y:0,width:800,height:500))
        XCTAssertEqual(view.wheelTarget,.scrollback)
        view.feed(text:"\u{1b}[?1049h")
        XCTAssertEqual(view.wheelTarget,.arrowKeys)
        view.feed(text:"\u{1b}[?1000h")
        XCTAssertEqual(view.wheelTarget,.mouseReports)
        view.feed(text:"\u{1b}[?1000l\u{1b}[?1049l")
        XCTAssertEqual(view.wheelTarget,.scrollback)
    }
    func testArrowKeys() {
        XCTAssertEqual(SessionTerminal.arrowKeys(lines:2,applicationCursor:true),Array("\u{1b}OA\u{1b}OA".utf8))
        XCTAssertEqual(SessionTerminal.arrowKeys(lines:-1,applicationCursor:false),Array("\u{1b}[B".utf8))
    }
    func testSmallTrackpadMovesAddUp() {
        var carry: CGFloat = 0
        XCTAssertEqual(SessionTerminal.wheelSteps(0.5,per:1,carry:&carry),0)
        XCTAssertEqual(SessionTerminal.wheelSteps(0.75,per:1,carry:&carry),1)
        XCTAssertEqual(SessionTerminal.wheelSteps(-1,per:1,carry:&carry),-1)
        XCTAssertEqual(carry,0)
    }
}
