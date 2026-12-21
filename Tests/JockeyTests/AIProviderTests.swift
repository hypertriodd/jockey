import XCTest
@testable import Jockey

final class AIProviderTests: XCTestCase {
    func testRoutesAndKeySeparation() throws {
        let hosts: [AIProvider:String] = [.openAI:"api.openai.com",.claude:"api.anthropic.com",.deepSeek:"api.deepseek.com"]
        XCTAssertEqual(Set(AIProvider.allCases.map { $0.secret.service }).count,3)
        XCTAssertEqual(AIProvider.openAI.secret.service,"local.jockey.openai")
        for p in AIProvider.allCases {
            let r = try AIClient.makeRequest(provider:p,question:"Why?",text:"sample",image:nil,key:"test-only")
            XCTAssertEqual(r.url?.host,hosts[p])
            XCTAssertEqual(r.value(forHTTPHeaderField:"x-api-key"),p == .claude ? "test-only" : nil)
            XCTAssertEqual(r.value(forHTTPHeaderField:"Authorization"),p == .claude ? nil : "Bearer test-only")
            let body = String(decoding:try XCTUnwrap(r.httpBody),as:UTF8.self)
            XCTAssertTrue(body.contains("sample"))
            XCTAssertTrue(body.contains(p.model))
            XCTAssertFalse(body.contains("test-only"))
            let image = try AIClient.payload(provider:p,question:"Explain",text:"omit",image:Data([1,2,3]))
            let json = String(decoding:image,as:UTF8.self)
            XCTAssertTrue(json.contains("AQID"))
            XCTAssertFalse(json.contains("omit"))
            XCTAssertTrue(json.contains(p == .claude ? "media_type" : "image_url"))
        }
    }

    func testAnswers() throws {
        let deep = #"{"choices":[{"message":{"content":"Result"},"finish_reason":"stop"}]}"#
        let claude = #"{"content":[{"type":"text","text":"Result"}],"stop_reason":"end_turn"}"#
        XCTAssertEqual(try AIClient.answer(Data(deep.utf8),provider:.deepSeek),"Result")
        XCTAssertEqual(try AIClient.answer(Data(claude.utf8),provider:.claude),"Result")
        XCTAssertThrowsError(try AIClient.answer(Data(deep.utf8),provider:.claude))
    }
}
