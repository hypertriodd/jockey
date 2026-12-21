import XCTest
@testable import Jockey

final class ChatTests: XCTestCase {
    @MainActor func testStartsHiddenAndIsolated() async {
        let a = SessionChat()
        let b = SessionChat()
        XCTAssertFalse(a.visible)
        a.open()
        XCTAssertTrue(a.visible)
        XCTAssertNil(a.review)
        XCTAssertFalse(b.visible)
        a.exchanges[.openAI] = [ChatExchange(question:"test",answer:"answer")]
        a.provider = .claude
        XCTAssertTrue(a.messages.isEmpty)
        a.provider = .openAI
        XCTAssertEqual(a.messages.count,1)
        XCTAssertTrue(b.messages.isEmpty)
    }
    func testFollowUpLimit() {
        let items = (1...5).map { ChatExchange(question:"question-\($0)",answer:"ok") }
        let prompt = ChatExchange.prompt("next",history:items)
        XCTAssertFalse(prompt.contains("question-1"))
        XCTAssertTrue(prompt.contains("question-5"))
        XCTAssertEqual(ChatExchange.prompt("next",history:[]),"next")
    }
}
