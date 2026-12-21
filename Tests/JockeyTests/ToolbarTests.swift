import XCTest
@testable import Jockey

final class ToolbarTests: XCTestCase {
    func testOrderRoundTrip() {
        let actions = SessionAction.allCases
        let moved = SessionAction.moving(.ask,onto:.copy,in:actions)
        XCTAssertEqual(moved.first,.ask)
        XCTAssertEqual(SessionAction.decode(SessionAction.encode(moved)),moved)
        XCTAssertEqual(SessionAction.moving(.ask,onto:.close,in:moved).last,.ask)
        XCTAssertEqual(SessionAction.decode(""),actions)
        let restored = SessionAction.decode("Export|Unknown|Export")
        XCTAssertEqual(restored.first,.export)
        XCTAssertEqual(restored.count,actions.count)
        XCTAssertEqual(Set(restored),Set(actions))
    }
    @MainActor func testSelectionPreview() async {
        let chat = SessionChat()
        chat.draft = "Keep this draft"
        chat.ask(selection:"   \n")
        XCTAssertTrue(chat.visible)
        XCTAssertNil(chat.review)
        chat.ask(selection:"  one\ntwo")
        XCTAssertEqual(chat.review?.selection,"  one\ntwo")
        XCTAssertNil(chat.review?.image)
        XCTAssertEqual(chat.draft,"Keep this draft")
        XCTAssertFalse(chat.sending)
    }
    func testQuotedLog() throws {
        for provider in AIProvider.allCases {
            let data = try AIClient.payload(provider:provider,question:"Check this and analyze:",text:"line 1\nline 2",image:nil)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with:data) as? [String:Any])
            let messages = try XCTUnwrap(json[provider == .openAI ? "input" : "messages"] as? [[String:Any]])
            let blocks = try XCTUnwrap(messages.last?["content"] as? [[String:String]])
            XCTAssertEqual(blocks.compactMap { $0["text"] },["Check this and analyze:","“line 1\nline 2”"])
        }
    }
}
