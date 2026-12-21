import XCTest
@testable import Jockey

final class AIClientTests: XCTestCase {
    func testSelectionOnly() throws {
        let data = try AIClient.payload(question:"Explain",text:"edited excerpt",image:nil)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with:data) as? [String:Any])
        XCTAssertEqual(body["store"] as? Bool,false)
        XCTAssertNil(body["tools"])
        let input = try XCTUnwrap(body["input"] as? [[String:Any]])
        XCTAssertEqual(input.count,1)
        let parts = try XCTUnwrap(input.first?["content"] as? [[String:String]])
        XCTAssertEqual(parts.map { $0["type"] ?? "" },["input_text","input_text"])
        XCTAssertEqual(parts.last?["text"],"“edited excerpt”")
    }
    func testImageExcludesOtherText() throws {
        let data = try AIClient.payload(question:"Explain",text:"hidden marker",image:Data([1,2,3]))
        let json = String(decoding:data,as:UTF8.self)
        XCTAssertTrue(json.contains("input_image"))
        XCTAssertTrue(json.contains("AQID"))
        XCTAssertFalse(json.contains("hidden marker"))
    }
    func testResponse() throws {
        let sample = #"{"status":"completed","output":[{"type":"reasoning"},{"type":"message","content":[{"type":"output_text","text":"First"},{"type":"output_text","text":"Second"}]}]}"#
        XCTAssertEqual(try AIClient.answer(Data(sample.utf8)),"First\nSecond")
        let refusal = #"{"output":[{"content":[{"type":"refusal","refusal":"Unavailable"}]}]}"#
        XCTAssertEqual(try AIClient.answer(Data(refusal.utf8)),"Unavailable")
        XCTAssertThrowsError(try AIClient.answer(Data(#"{"output":[]}"#.utf8)))
    }
}
