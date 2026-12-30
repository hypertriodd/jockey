import AppKit
import SwiftTerm

/// A terminal view connected to a local process. Used instead of SwiftTerm's
/// LocalProcessTerminalView, which lets remote output replace the Mac clipboard
/// (OSC 52), opens links of any URL scheme and cannot end its child process.
final class SessionTerminal: TerminalView, TerminalViewDelegate, ObservableObject {
    private var process: LocalProcess?
    private var relay: ProcessRelay?
    var running: Bool { relay?.exited == false }
    /// The program has exited, such as after a lost connection. Published for the tab's menu.
    @Published private(set) var ended = false
    /// Trackpad travel not yet sent to a full-screen program (see ScrollWheel.swift).
    var wheelCarry: CGFloat = 0

    override init(frame: CGRect) {
        super.init(frame:frame)
        terminalDelegate = self
        _ = Self.wheelMonitor
    }
    required init?(coder: NSCoder) {
        super.init(coder:coder)
        terminalDelegate = self
        _ = Self.wheelMonitor
    }

    static func environment(_ base: [String:String]) -> [String:String] {
        var env = base
        env["TERM"] = "xterm-256color"
        // Apps opened from Finder have no locale, which breaks non-ASCII text.
        if env["LANG"] == nil && env["LC_ALL"] == nil && env["LC_CTYPE"] == nil { env["LANG"] = "en_US.UTF-8" }
        return env
    }

    /// Modes a program can leave behind when its connection drops: alternate screen, mouse
    /// reporting, bracketed paste, hidden cursor, scroll region and similar. Scrollback stays.
    private static let resetModes = "\u{18}\u{1b}[?1049l\u{1b}[?1000l\u{1b}[?1002l\u{1b}[?1003l\u{1b}[?1004l"
        + "\u{1b}[?1006l\u{1b}[?2004l\u{1b}[=0u\u{1b}[?1l\u{1b}>\u{1b}[4l\u{1b}[?6l\u{1b}[?7h"
        + "\u{1b}7\u{1b}[r\u{1b}8\u{1b}(B\u{1b}[0m\u{1b}[?25h"

    /// Starts the program, or starts a new one below the old output once the last has exited.
    func start(executable: String, args: [String]) {
        guard !running else { return }
        if process != nil {
            // Leaving an alternate screen that is not in use would move the cursor.
            let reset = !getTerminal().buffer.isReflowEnabled
                ? Self.resetModes : Self.resetModes.replacingOccurrences(of:"\u{1b}[?1049l",with:"")
            feed(text:reset + "\r\n")
            process = nil
        }
        recentOutput = []
        markActive()    // otherwise a long-disconnected tab would close as idle at once
        let relay = ProcessRelay(view:self)
        let child = LocalProcess(delegate:relay)
        let env = Self.environment(ProcessInfo.processInfo.environment).map { $0.key + "=" + $0.value }
        child.startProcess(executable:executable,args:args,environment:env)
        guard child.running else {
            relay.exited = true
            ended = true
            feed(text:"Could not start " + executable + "\r\n")
            return
        }
        // Keep this terminal's descriptor out of processes started by later tabs.
        _ = fcntl(child.childfd,F_SETFD,FD_CLOEXEC)
        relay.pid = child.shellPid
        relay.process = child
        process = child
        self.relay = relay
        ended = false
    }
    fileprivate func isCurrent(_ relay: ProcessRelay) -> Bool { self.relay === relay }
    fileprivate func exited(_ relay: ProcessRelay) {
        if isCurrent(relay) { ended = true }
    }

    /// Hangs up the whole process group, as closing a terminal window does.
    /// Interactive shells ignore SIGTERM.
    func terminate() {
        guard let relay, !relay.exited, relay.pid > 0 else { return }
        if killpg(relay.pid,SIGHUP) != 0 { kill(relay.pid,SIGHUP) }
    }

    // Multi-line or escape-laden clipboard text must not be able to run by itself
    // in applications that support bracketed paste.
    static func pasteText(_ text: String, bracketed: Bool) -> String {
        let lines = text.replacingOccurrences(of:"\r\n",with:"\r").replacingOccurrences(of:"\n",with:"\r")
        var clean = String.UnicodeScalarView()
        clean.append(contentsOf:lines.unicodeScalars.filter {
            $0 == "\t" || $0 == "\r" || !($0.value < 32 || (127...159).contains($0.value))
        })
        let result = String(clean)
        return bracketed && !result.isEmpty ? "\u{1b}[200~" + result + "\u{1b}[201~" : result
    }
    override func paste(_ sender: Any) {
        guard let text = NSPasteboard.general.string(forType:.string) else { return }
        send(txt:Self.pasteText(text,bracketed:getTerminal().bracketedPasteMode))
    }

    // MARK: Size

    /// SwiftTerm resizes the terminal only when `frame` is assigned. AppKit layout can
    /// call setFrameSize directly, which left the terminal at its old rows and columns:
    /// the remote shell got the wrong size and partial redraws landed on the wrong
    /// rows until the window was resized. Route those calls through `frame`.
    ///
    /// Layout can also pass through an almost empty size while a tab appears. Shrinking
    /// the terminal to a couple of columns garbles the screen and makes the remote shell
    /// redraw a prompt it thinks wrapped over many lines, moving the cursor to the top.
    /// Such sizes leave the terminal as it is.
    private var syncingSize = false
    static func usable(_ size: NSSize) -> Bool { size.width >= 160 && size.height >= 60 }

    override var frame: NSRect {
        get { super.frame }
        set {
            if Self.usable(newValue.size) {
                let nested = syncingSize
                syncingSize = true
                super.frame = newValue          // SwiftTerm resizes the terminal and redraws
                syncingSize = nested
            } else {
                syncingSize = true              // view only; the terminal keeps its size
                setFrameOrigin(newValue.origin)
                setFrameSize(newValue.size)
                syncingSize = false
            }
        }
    }
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        guard !syncingSize, Self.usable(newSize) else { return }
        frame = NSRect(origin:frame.origin,size:newSize)
    }

    /// The remote side hears about a new size only once resizing has paused, so
    /// intermediate layout sizes never reach the shell.
    private var pendingWinSize: DispatchWorkItem?
    private func scheduleWinSize() {
        pendingWinSize?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.running, let process = self.process, process.childfd >= 0 else { return }
            var size = self.windowSize()
            _ = PseudoTerminalHelpers.setWinSize(masterPtyDescriptor:process.childfd,windowSize:&size)
        }
        pendingWinSize = work
        DispatchQueue.main.asyncAfter(deadline:.now() + 0.15,execute:work)
    }

    // MARK: Idle tracking

    /// Last keyboard input or program output, used to close forgotten sessions.
    private(set) var lastActivity = Date()
    func markActive() { lastActivity = Date() }

    // MARK: Automatic password login

    /// Waiting to answer the first OpenSSH password prompt of this connection.
    private struct PendingLogin {
        let prompt: String
        let password: @MainActor () async -> Data?
        let deadline: Date
    }
    private var pendingLogin: PendingLogin?
    private var recentOutput: [UInt8] = []

    /// Types `password` followed by Return once, when OpenSSH asks for exactly this
    /// login and address within the first two minutes. Other prompts (sudo, su, ssh to
    /// another host, key passphrases) are ignored, and a rejected password is not
    /// retried, so a wrong saved password cannot lock the account.
    func fillPasswordAutomatically(login: String, address: String, password: @escaping @MainActor () async -> Data?) {
        guard !login.isEmpty, !address.isEmpty else { return }
        pendingLogin = PendingLogin(prompt:(login + "@" + address).lowercased(),password:password,
                                    deadline:Date().addingTimeInterval(120))
    }

    /// True when the last line of `output` is OpenSSH's password prompt for `target`
    /// ("user@host"): "user@host's password:" or keyboard-interactive "(user@host) Password:".
    static func isPasswordPrompt(_ output: String, target: String) -> Bool {
        // Split on scalars: Swift treats "\r\n" as one Character.
        let last = output.components(separatedBy:.newlines).last ?? ""
        let line = last.trimmingCharacters(in:.whitespaces).lowercased()
        return line == target + "'s password:" || line == "(" + target + ") password:"
    }

    fileprivate func watchForPasswordPrompt(_ data: ArraySlice<UInt8>) {
        guard let pending = pendingLogin else { return }
        guard Date() < pending.deadline else { pendingLogin = nil; recentOutput = []; return }
        recentOutput.append(contentsOf:data)
        if recentOutput.count > 1024 { recentOutput.removeFirst(recentOutput.count - 1024) }
        guard Self.isPasswordPrompt(String(decoding:recentOutput,as:UTF8.self),target:pending.prompt) else { return }
        pendingLogin = nil
        recentOutput = []
        // The provider may wait for Touch ID; SSH keeps waiting at its prompt meanwhile.
        Task { @MainActor [weak self] in
            guard let password = await pending.password(), !password.isEmpty,
                  let self, self.running else { return }
            self.process?.send(data:ArraySlice(Array(password) + [13]))
            self.markActive()
        }
    }

    static func safeLink(_ link: String) -> URL? {
        guard let url = URL(string:link), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https", url.host?.isEmpty == false else { return nil }
        return url
    }

    // MARK: TerminalViewDelegate
    func send(source: TerminalView, data: ArraySlice<UInt8>) {
        markActive()
        process?.send(data:data)
    }
    func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
        guard running, let process, process.childfd >= 0 else { return }
        scheduleWinSize()
    }
    func requestOpenLink(source: TerminalView, link: String, params: [String:String]) {
        guard let url = Self.safeLink(link) else { NSSound.beep(); return }
        let alert = NSAlert()
        alert.messageText = "Open this link from the terminal?"
        alert.informativeText = url.absoluteString
        alert.addButton(withTitle:"Cancel")
        alert.addButton(withTitle:"Open")
        if alert.runModal() == .alertSecondButtonReturn { NSWorkspace.shared.open(url) }
    }
    /// Deliberately ignored: a server must not write to the Mac clipboard.
    func clipboardCopy(source: TerminalView, content: Data) {}
    func setTerminalTitle(source: TerminalView, title: String) {}
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
    func scrolled(source: TerminalView, position: Double) {}
    func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}

    func windowSize() -> winsize {
        let terminal = getTerminal()
        return winsize(ws_row:UInt16(clamping:terminal.rows),ws_col:UInt16(clamping:terminal.cols),
                       ws_xpixel:UInt16(clamping:Int(frame.width)),ws_ypixel:UInt16(clamping:Int(frame.height)))
    }
}

/// LocalProcess holds its delegate unowned and can deliver output after its tab
/// has closed, so each relay lives as long as the app and only refers weakly to the view.
/// All callbacks arrive on the main queue.
private final class ProcessRelay: LocalProcessDelegate {
    private static var retained: [ProcessRelay] = []
    weak var view: SessionTerminal?
    var process: LocalProcess?
    var pid: pid_t = 0
    var exited = false

    init(view: SessionTerminal) {
        self.view = view
        Self.retained.append(self)
    }
    func processTerminated(_ source: LocalProcess, exitCode: Int32?) {
        exited = true
        process = nil
        MainActor.assumeIsolated { view?.exited(self) }
    }
    func dataReceived(slice: ArraySlice<UInt8>) {
        MainActor.assumeIsolated {
            // Late output from before a reconnect must not mix with the new connection.
            guard let view, view.isCurrent(self) else { return }
            view.feed(byteArray:slice)
            view.markActive()
            view.watchForPasswordPrompt(slice)
        }
    }
    func getWindowSize() -> winsize {
        MainActor.assumeIsolated { view?.windowSize() ?? winsize() }
    }
}

/// Closing forgotten remote sessions after a period with no typing and no output.
enum IdlePolicy {
    /// Minutes offered in the sidebar; 0 means never.
    static let choices = [0,5,15,30,60,120]
    static let defaultMinutes = 5
    /// A banner with Keep open appears this long before a session closes.
    static let warning: TimeInterval = 60

    static func limit(minutes: Int) -> TimeInterval? { minutes > 0 ? TimeInterval(minutes) * 60 : nil }
    /// Seconds left before closing, or nil when idle closing is off.
    static func remaining(idle: TimeInterval, minutes: Int) -> TimeInterval? {
        limit(minutes:minutes).map { $0 - idle }
    }
    static func label(_ minutes: Int) -> String { minutes == 0 ? "Never" : String(minutes) + " minutes" }
}
