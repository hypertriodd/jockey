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

    func testPasswordPromptMatchesOnlyThisLoginAndAddress() {
        let target = "penjaga@103.104.138.40"
        XCTAssertTrue(SessionTerminal.isPasswordPrompt("banner\r\npenjaga@103.104.138.40's password: ",target:target))
        XCTAssertTrue(SessionTerminal.isPasswordPrompt("(penjaga@103.104.138.40) Password: ",target:target))
        XCTAssertFalse(SessionTerminal.isPasswordPrompt("root@103.104.138.40's password: ",target:target))
        XCTAssertFalse(SessionTerminal.isPasswordPrompt("penjaga@10.0.0.9's password: ",target:target))
        XCTAssertFalse(SessionTerminal.isPasswordPrompt("[sudo] password for penjaga: ",target:target))
        XCTAssertFalse(SessionTerminal.isPasswordPrompt("Password: ",target:target))
        XCTAssertFalse(SessionTerminal.isPasswordPrompt("Enter passphrase for key '/Users/x/.ssh/id_ed25519': ",target:target))
        XCTAssertFalse(SessionTerminal.isPasswordPrompt("penjaga@103.104.138.40's password: \r\n[penjaga@jump ~]$ ",target:target))
    }
    func testSavedPasswordIsTypedOnceAtThePrompt() async throws {
        let view = terminal()
        var reads = 0
        view.fillPasswordAutomatically(login:"tester",address:"example.test") { reads += 1; return Data("s3cret".utf8) }
        let script = "printf \"tester@example.test's password: \"; read a; echo got:$a; " +
                     "printf \"tester@example.test's password: \"; read -t 1 b; echo second:${b:-none}"
        view.start(executable:"/bin/sh",args:["-c",script])
        try await waitFor { self.text(view).contains("second:") && !view.running }
        XCTAssertTrue(text(view).contains("got:s3cret"))
        XCTAssertTrue(text(view).contains("second:none"))
        XCTAssertEqual(reads,1)
    }

    func testRestartKeepsOutputAndResetsModes() async throws {
        let view = terminal()
        view.start(executable:"/bin/sh",args:["-c","echo first; printf '\\033[?2004h\\033[?1049h'"])
        XCTAssertFalse(view.ended)
        try await waitFor { view.ended && !view.getTerminal().buffer.isReflowEnabled }
        view.start(executable:"/bin/sh",args:["-c","echo second; sleep 1"])
        XCTAssertFalse(view.ended)
        XCTAssertTrue(view.running)
        try await waitFor { self.text(view).contains("second") }
        XCTAssertTrue(text(view).contains("first"))
        XCTAssertFalse(view.getTerminal().bracketedPasteMode)
        try await waitFor { view.ended }
    }
    func testIdlePolicyDefaultsToFiveMinutes() {
        XCTAssertEqual(IdlePolicy.defaultMinutes,5)
        XCTAssertNil(IdlePolicy.limit(minutes:0))
        XCTAssertEqual(IdlePolicy.limit(minutes:5),300)
        XCTAssertEqual(IdlePolicy.remaining(idle:250,minutes:5),50)
        XCTAssertTrue(IdlePolicy.choices.contains(IdlePolicy.defaultMinutes))
    }
    func testOutputAndTypingMarkActivityButSilenceDoesNot() async throws {
        let view = terminal()
        let start = view.lastActivity
        view.start(executable:"/bin/sh",args:["-c","sleep 0.5; echo output; sleep 2"])
        try await Task.sleep(nanoseconds:1_200_000_000)
        let afterOutput = view.lastActivity
        XCTAssertGreaterThan(afterOutput,start)
        try await Task.sleep(nanoseconds:1_000_000_000)
        XCTAssertEqual(view.lastActivity,afterOutput)
        view.send(source:view,data:ArraySlice(Array("x".utf8)))
        XCTAssertGreaterThan(view.lastActivity,afterOutput)
        view.terminate()
    }

    func testDeniedApprovalTypesNothing() async throws {
        let view = terminal()
        view.fillPasswordAutomatically(login:"tester",address:"example.test") { nil }
        view.start(executable:"/bin/sh",args:["-c","printf \"tester@example.test's password: \"; read -t 2 a; echo got:${a:-none}"])
        try await waitFor { self.text(view).contains("got:") && !view.running }
        XCTAssertTrue(text(view).contains("got:none"))
    }

    func testSetFrameSizeResizesTheTerminal() {
        let view = terminal()
        let rows = view.getTerminal().rows
        view.setFrameSize(NSSize(width:800,height:200))
        XCTAssertLessThan(view.getTerminal().rows,rows)
        view.setFrameSize(NSSize(width:800,height:500))
        XCTAssertEqual(view.getTerminal().rows,rows)
    }

    func testTinyLayoutSizesLeaveTheTerminalAlone() {
        let view = terminal()
        let before = (view.getTerminal().cols,view.getTerminal().rows)
        view.setFrameSize(.zero)
        view.frame = NSRect(x:0,y:0,width:40,height:500)
        XCTAssertEqual(view.getTerminal().cols,before.0)
        XCTAssertEqual(view.getTerminal().rows,before.1)
    }
    func testShellSeesTheSettledSize() async throws {
        let view = terminal()
        view.start(executable:"/bin/sh",args:["-c","sleep 1.2; echo size:$(stty size)"])
        try await Task.sleep(nanoseconds:200_000_000)
        view.setFrameSize(NSSize(width:600,height:300))
        view.setFrameSize(NSSize(width:820,height:260))
        try await waitFor { self.text(view).contains("size:") && !view.running }
        let t = view.getTerminal()
        XCTAssertTrue(text(view).contains("size:\(t.rows) \(t.cols)"))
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
