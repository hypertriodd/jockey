import XCTest
@testable import Jockey

final class ScriptTests: XCTestCase {
    func testOneLineIsTypedAsIs() {
        XCTAssertEqual(Script(body:"cd /srv\n").input(bracketed:false),"cd /srv")
        XCTAssertEqual(Script(body:"uptime",run:true).input(bracketed:true),"\u{1b}[200~uptime\u{1b}[201~\r")
    }
    func testSeveralLinesBecomeOneBashCommand() {
        XCTAssertEqual(Script(body:"a\r\nb 'c'").command,"bash -c 'a\nb '\\''c'\\'''")
        XCTAssertEqual(Script(body:"if x\n\ty").input(bracketed:false),"bash -c 'if x\r    y'")
    }
    func testProblems() {
        XCTAssertNotNil(Script(body:" \n").problem)
        XCTAssertNotNil(Script(body:String(repeating:"x",count:Script.limit + 1)).problem)
        XCTAssertNil(Script(body:"uptime").problem)
    }
    @MainActor func testLibraryPersists() throws {
        let suite = "jockey-tests-" + UUID().uuidString
        let store = try XCTUnwrap(UserDefaults(suiteName:suite))
        defer { store.removePersistentDomain(forName:suite) }
        ScriptLibrary(store:store).scripts = [Script(name:"Update",body:"sudo apt update")]
        XCTAssertEqual(ScriptLibrary(store:store).scripts.first?.name,"Update")
    }
    func testPasswordNamesAndValidity() {
        var p = SavedPassword(name:"sudo")
        let account = p.secret.account
        p.name = "web sudo"
        XCTAssertEqual(p.secret.account,account)
        XCTAssertTrue(SavedPassword.valid("p@ss word"))
        XCTAssertFalse(SavedPassword.valid(""))
        XCTAssertFalse(SavedPassword.valid("a\nb"))
    }
}
