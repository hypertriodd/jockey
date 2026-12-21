import XCTest
import AppKit
@testable import Jockey

@MainActor
final class SessionTerminalTests: XCTestCase {
    private func waitFor(_ condition: () -> Bool) async throws {
        for _ in 0..<250 where !condition() { try await Task.sleep(nanoseconds:20_000_000) }
        XCTAssertTrue(condition())
    }
    private func text(_ view: SessionTerminal) -> String {
        String(decoding:view.getTerminal().getBufferAsData(kind:.active,encoding:.utf8),as:UTF8.self)
    }
    private func terminal() -> SessionTerminal {
        SessionTerminal(frame:NSRect(x:0,y:0,width:800,height:500))
    }

    func testProcessGetsEnvironmentAndOutputArrives() async throws {
        setenv("JOCKEY_TEST_AGENT","agent-marker",1)
        defer { unsetenv("JOCKEY_TEST_AGENT") }
        let view = terminal()
        view.start(executable:"/bin/sh",args:["-c","echo $JOCKEY_TEST_AGENT:$TERM"])
        try await waitFor { self.text(view).contains("agent-marker:xterm-256color") && !view.running }
    }
    func testTerminateEndsInteractiveShell() async throws {
        let view = terminal()
        view.start(executable:"/bin/zsh",args:["-f","-i"])
        try await Task.sleep(nanoseconds:500_000_000)
        XCTAssertTrue(view.running)
        view.terminate()
        try await waitFor { !view.running }
    }
    func testClosedViewSurvivesLateOutput() async throws {
        var view: SessionTerminal? = terminal()
        view?.start(executable:"/bin/sh",args:["-c","sleep 0.2; echo late"])
        view = nil
        try await Task.sleep(nanoseconds:600_000_000)
    }
    func testRemoteOutputCannotWriteClipboard() {
        let before = NSPasteboard.general.changeCount
        terminal().feed(text:"\u{1b}]52;c;aGVsbG8=\u{07}")
        XCTAssertEqual(NSPasteboard.general.changeCount,before)
    }
    func testPasteIsSanitized() {
        XCTAssertEqual(SessionTerminal.pasteText("a\r\nb\nc",bracketed:false),"a\rb\rc")
        XCTAssertEqual(SessionTerminal.pasteText("x\u{1b}[201~\nrm",bracketed:true),"\u{1b}[200~x[201~\rrm\u{1b}[201~")
        XCTAssertEqual(SessionTerminal.pasteText("",bracketed:true),"")
    }
    func testOnlyWebLinks() {
        XCTAssertNotNil(SessionTerminal.safeLink("https://example.org/a"))
        for bad in ["file:///etc/passwd","ssh://host","x-apple.systempreferences:","/bin/sh","https:"] {
            XCTAssertNil(SessionTerminal.safeLink(bad))
        }
    }
    func testLocale() {
        XCTAssertEqual(SessionTerminal.environment([:])["LANG"],"en_US.UTF-8")
        XCTAssertNil(SessionTerminal.environment(["LC_ALL":"C"])["LANG"])
    }
}
