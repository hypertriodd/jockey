import Foundation
import Combine

/// One row in a file browser pane.
struct FileEntry: Identifiable, Hashable {
    enum Kind { case folder, file, link }
    var id: String { name }
    let name: String
    let kind: Kind
    let size: Int64
    let modified: Date?
    var hidden: Bool { name.hasPrefix(".") }

    static func sorted(_ entries: [FileEntry]) -> [FileEntry] {
        entries.sorted { a,b in
            (a.kind == .folder) != (b.kind == .folder) ? a.kind == .folder
                : a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }
}

/// Absolute POSIX paths, as used on the server and on this Mac.
enum FilePath {
    static func join(_ folder: String, _ name: String) -> String {
        folder.hasSuffix("/") ? folder + name : folder + "/" + name
    }
    static func parent(_ path: String) -> String {
        guard path != "/" else { return "/" }
        let up = (path as NSString).deletingLastPathComponent
        return up.isEmpty ? "/" : up
    }
    /// An absolute path with `.`, `..` and repeated slashes resolved; nil when not absolute
    /// or when it contains control characters.
    static func normalized(_ path: String) -> String? {
        guard path.hasPrefix("/"), path.rangeOfCharacter(from:.controlCharacters) == nil else { return nil }
        var parts: [Substring] = []
        for part in path.split(separator:"/") {
            if part == "." { continue }
            if part == ".." { if !parts.isEmpty { parts.removeLast() }; continue }
            parts.append(part)
        }
        return "/" + parts.joined(separator:"/")
    }
    /// A name a person typed for a new folder or a rename: one path component.
    static func validName(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && !name.contains("/")
            && name.rangeOfCharacter(from:.controlCharacters) == nil
    }
}

/// Builds `sftp -b` batch lines and reads their output.
enum SFTPBatch {
    /// A path argument. sftp expands wildcards in some arguments (`ls`, `rm`, the source
    /// of `get` and `put`) and reads others literally (`mkdir`, `rmdir`, `rename`, the
    /// destination of `get` and `put`); each needs its own escaping so that names like
    /// `star*`, `brack[1]`, `back\slash` or `a b` mean only themselves.
    enum Arg {
        case pattern(String)
        case literal(String)
    }
    /// Only absolute paths are accepted, so no argument can look like a flag.
    static func encode(_ arg: Arg) -> String? {
        switch arg {
        case .pattern(let path):
            guard path.hasPrefix("/"), path.rangeOfCharacter(from:.controlCharacters) == nil else { return nil }
            var out = ""
            for c in path {
                if "\\*?[]\"' \t#".contains(c) { out.append("\\") }
                out.append(c)
            }
            return out
        case .literal(let path):
            guard path.hasPrefix("/"), path.rangeOfCharacter(from:.controlCharacters) == nil else { return nil }
            return "\"" + path.replacingOccurrences(of:"\\",with:"\\\\").replacingOccurrences(of:"\"",with:"\\\"") + "\""
        }
    }
    static func line(_ command: String, _ args: Arg...) -> String? {
        var parts = [command]
        for a in args {
            guard let e = encode(a) else { return nil }
            parts.append(e)
        }
        return parts.joined(separator:" ")
    }
    static func list(_ folder: String) -> String? { line("ls -lna",.pattern(folder)) }
    /// Copies into an existing folder, keeping the name. Naming the folder rather than the
    /// target path makes a folder merge into one of the same name instead of nesting in it.
    static func download(_ remote: String, into folder: String) -> String? { line("get -r",.pattern(remote),.literal(folder)) }
    static func upload(_ local: String, into folder: String) -> String? { line("put -r",.pattern(local),.literal(folder)) }
    static func makeFolder(_ path: String) -> String? { line("mkdir",.literal(path)) }
    static func rename(_ from: String, to: String) -> String? { line("rename",.literal(from),.literal(to)) }
    static func remove(_ path: String, folder: Bool) -> String? {
        folder ? line("rmdir",.literal(path)) : line("rm",.pattern(path))
    }
    /// With `-a`, a folder's listing includes its own `.` entry; a file's does not.
    static func isFolder(_ output: String, folder: String) -> Bool {
        let own = " " + (folder.hasSuffix("/") ? folder : folder + "/") + "."
        return output.components(separatedBy:"\n").contains { $0.hasSuffix(own) || $0.hasSuffix(own + "\r") }
    }

    /// `Remote working directory: /home/user` from the `pwd` command.
    static func workingDirectory(_ output: String) -> String? {
        let marker = "Remote working directory: "
        for line in output.components(separatedBy:.newlines) where line.hasPrefix(marker) {
            let path = String(line.dropFirst(marker.count))
            if path.hasPrefix("/") { return path }
        }
        return nil
    }

    private static let row = try! NSRegularExpression(pattern:
        #"^([-dlcbps])\S{9}\S*\s+\S+\s+\S+\s+\S+\s+(\d+)\s+([A-Z][a-z]{2})\s+(\d{1,2})\s+(\d{1,2}:\d{2}|\d{4}) (.+)$"#)
    private static let months = ["Jan","Feb","Mar","Apr","May","Jun","Jul","Aug","Sep","Oct","Nov","Dec"]

    /// Parses `ls -lna "<folder>"` output. sftp prints each entry as the folder path
    /// followed by its name, so the name is whatever follows that prefix.
    static func listing(_ output: String, folder: String, now: Date = Date()) -> [FileEntry] {
        let prefix = folder.hasSuffix("/") ? folder : folder + "/"
        var entries: [FileEntry] = []
        for line in output.components(separatedBy:"\n") {
            let text = line.hasSuffix("\r") ? String(line.dropLast()) : line
            let ns = text as NSString
            guard let m = row.firstMatch(in:text,range:NSRange(location:0,length:ns.length)) else { continue }
            func group(_ i: Int) -> String { ns.substring(with:m.range(at:i)) }
            let path = group(6)
            guard path.hasPrefix(prefix) else { continue }
            let name = String(path.dropFirst(prefix.count))
            guard FilePath.validName(name) else { continue }
            let kind: FileEntry.Kind = group(1) == "d" ? .folder : group(1) == "l" ? .link : .file
            entries.append(FileEntry(name:name,kind:kind,size:Int64(group(2)) ?? 0,
                                     modified:date(month:group(3),day:group(4),timeOrYear:group(5),now:now)))
        }
        return entries
    }

    /// `Dec 22 02:26` (within the last six months, year omitted) or `Jan  1  2023`.
    static func date(month: String, day: String, timeOrYear: String, now: Date) -> Date? {
        guard let m = months.firstIndex(of:month), let d = Int(day) else { return nil }
        var calendar = Calendar(identifier:.gregorian)
        calendar.timeZone = .current
        var parts = DateComponents(month:m + 1,day:d)
        if timeOrYear.contains(":") {
            let hm = timeOrYear.split(separator:":")
            parts.hour = Int(hm[0]); parts.minute = Int(hm[1])
            parts.year = calendar.component(.year,from:now)
            if let guess = calendar.date(from:parts), guess > now.addingTimeInterval(86_400) {
                parts.year = parts.year! - 1
            }
        } else {
            parts.year = Int(timeOrYear)
        }
        return calendar.date(from:parts)
    }
}

/// Runs `/usr/bin/sftp -b -` with a batch on standard input.
final class SFTPClient: @unchecked Sendable {
    struct Result {
        let status: Int32
        let output: String
        let error: String
        var ok: Bool { status == 0 }
        /// The first useful error line sftp printed.
        var message: String {
            let lines = error.components(separatedBy:.newlines).map { $0.trimmingCharacters(in:.whitespaces) }
                .filter { !$0.isEmpty && !$0.hasPrefix("sftp>") }
            return lines.first ?? (status == 15 || status == -15 ? "Cancelled." : "sftp exited with status " + String(status) + ".")
        }
    }

    /// Arguments placed before `-b -`, ending with the destination when there is one.
    let arguments: [String]
    private let lock = NSLock()
    private var running: Set<Process> = []

    init(arguments: [String]) { self.arguments = arguments }

    func run(_ batch: [String]) async -> Result {
        let process = Process()
        process.executableURL = URL(fileURLWithPath:"/usr/bin/sftp")
        let destination = arguments.last.map { [$0] } ?? []
        let options = Array(arguments.dropLast(destination.count))
        process.arguments = ["-b","-"] + options + destination
        // C locale keeps month names in the format SFTPBatch.listing reads.
        var env = ProcessInfo.processInfo.environment
        env["LC_ALL"] = "C"
        process.environment = env
        let input = Pipe(), output = Pipe(), errors = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors
        return await withCheckedContinuation { done in
            DispatchQueue.global(qos:.userInitiated).async { [self] in
                do { try process.run() } catch {
                    done.resume(returning:Result(status:-1,output:"",error:error.localizedDescription))
                    return
                }
                lock.withLock { _ = running.insert(process) }
                let script = batch.joined(separator:"\n") + "\n"
                try? input.fileHandleForWriting.write(contentsOf:Data(script.utf8))
                try? input.fileHandleForWriting.close()
                let collected = Collected()
                let group = DispatchGroup()
                group.enter()
                DispatchQueue.global(qos:.userInitiated).async {
                    collected.out = output.fileHandleForReading.readDataToEndOfFile()
                    group.leave()
                }
                let err = errors.fileHandleForReading.readDataToEndOfFile()
                group.wait()
                process.waitUntilExit()
                lock.withLock { _ = running.remove(process) }
                let status = process.terminationReason == .uncaughtSignal ? -process.terminationStatus : process.terminationStatus
                done.resume(returning:Result(status:status,output:String(decoding:collected.out,as:UTF8.self),
                                             error:String(decoding:err,as:UTF8.self)))
            }
        }
    }

    /// Local files that running transfers have open, and how far each was read.
    func openFiles() -> [OpenFile] {
        lock.withLock { running.filter(\.isRunning).map(\.processIdentifier) }.flatMap(OpenFile.list)
    }

    /// Stops every running transfer or listing.
    func cancel() {
        lock.withLock { for p in running where p.isRunning { p.terminate() } }
    }

    private final class Collected: @unchecked Sendable { var out = Data() }
}

/// Folder listings on this Mac.
enum LocalFiles {
    static func list(_ folder: String) throws -> [FileEntry] {
        let keys: [URLResourceKey] = [.isDirectoryKey,.isSymbolicLinkKey,.fileSizeKey,.contentModificationDateKey]
        let urls = try FileManager.default.contentsOfDirectory(at:URL(fileURLWithPath:folder,isDirectory:true),
                                                               includingPropertiesForKeys:keys)
        return urls.compactMap { url in
            guard let v = try? url.resourceValues(forKeys:Set(keys)) else { return nil }
            var kind: FileEntry.Kind = v.isDirectory == true ? .folder : .file
            if v.isSymbolicLink == true {
                kind = (try? url.resolvingSymlinksInPath().resourceValues(forKeys:[.isDirectoryKey]))?.isDirectory == true ? .folder : .link
            }
            return FileEntry(name:url.lastPathComponent,kind:kind,size:Int64(v.fileSize ?? 0),modified:v.contentModificationDate)
        }
    }
}

/// A two-pane file browser tab. One `ssh -M` login (shown in a terminal, so host-key
/// questions, password prompts, Touch ID auto-fill and errors work as in SSH tabs)
/// carries every listing and transfer through its control socket: the person logs in once.
@MainActor
final class FileBrowser: ObservableObject {
    enum Link: Equatable { case connecting, ready, ended }

    /// Tells this tab's drags apart from another tab's (another host's).
    let id = UUID()
    let host: Profile
    let socket: String
    let client: SFTPClient
    weak var terminal: SessionTerminal?

    @Published private(set) var link: Link = .connecting
    @Published private(set) var remoteFolder = ""
    @Published private(set) var remoteEntries: [FileEntry] = []
    @Published private(set) var remoteHome = "/"
    @Published private(set) var localFolder: String
    @Published private(set) var localEntries: [FileEntry] = []
    /// What is running now, such as "Uploading report.pdf".
    @Published private(set) var activity: String?
    /// How far the running upload or download is; nil until known.
    @Published private(set) var progress: TransferProgress?
    @Published var problem: String?

    /// Extra ssh options for the login, used by tests only.
    static var testSSHOptions: [String] = []
    static let localFolderKey = "files.localFolder"

    init(host: Profile, client: SFTPClient? = nil, socket: String? = nil) {
        self.host = host
        let path = socket ?? Self.socketPath()
        self.socket = path
        self.client = client ?? SFTPClient(arguments:["-o","ControlPath=" + path,"-o","ControlMaster=no"] + host.arguments(sftp:true))
        var folder = UserDefaults.standard.string(forKey:Self.localFolderKey) ?? NSHomeDirectory()
        var isFolder: ObjCBool = false
        if !FileManager.default.fileExists(atPath:folder,isDirectory:&isFolder) || !isFolder.boolValue { folder = NSHomeDirectory() }
        localFolder = folder
        reloadLocal()
    }

    /// A private, short path: Unix socket paths are limited to about 100 bytes.
    static func socketPath() -> String {
        let tag = String(UUID().uuidString.replacingOccurrences(of:"-",with:"").prefix(10)).lowercased()
        return (NSTemporaryDirectory() as NSString).appendingPathComponent("jockey-" + tag)
    }

    /// The login: no shell (-N), and a control socket that lives as long as this tab.
    func loginArguments(keepalive: Bool) -> [String] {
        ["-M","-S",socket,"-o","ControlPersist=no","-N"] + Self.testSSHOptions + host.arguments(sftp:false,keepalive:keepalive)
    }

    /// Follows the login until it is ready, then notices when it ends. Call after the
    /// terminal has started the login.
    func watch() {
        Task { [weak self] in
            while let self, !Task.isCancelled {
                switch self.link {
                case .connecting:
                    if self.terminal?.running != true { self.link = .ended; return }
                    if await self.loginReady() {
                        self.link = .ready
                        await self.openHome()
                    }
                case .ready:
                    if self.terminal?.running != true {
                        self.link = .ended
                        self.client.cancel()
                        return
                    }
                    // A long transfer is activity: keep the idle timer from closing the tab.
                    if self.activity != nil { self.terminal?.markActive() }
                case .ended:
                    return
                }
                try? await Task.sleep(nanoseconds:500_000_000)
            }
        }
    }

    /// Ready once the login has created its control socket and answers a check.
    func loginReady() async -> Bool {
        guard FileManager.default.fileExists(atPath:socket) else { return false }
        return await Self.exitStatus("/usr/bin/ssh",["-S",socket,"-O","check"] + host.arguments(sftp:false)) == 0
    }

    /// Stops transfers; closing the tab ends the login, which removes the socket.
    func shutdown() {
        client.cancel()
        link = .ended
    }

    // MARK: Server

    func openHome() async {
        let r = await client.run(["pwd"])
        remoteHome = SFTPBatch.workingDirectory(r.output) ?? "/"
        if !(await listRemote(remoteHome)) && remoteHome != "/" { _ = await listRemote("/") }
    }

    /// `keepProblem` leaves the message of the action that just ran on screen.
    @discardableResult
    func listRemote(_ folder: String? = nil, keepProblem: Bool = false) async -> Bool {
        let target = folder ?? remoteFolder
        guard let command = SFTPBatch.list(target) else {
            problem = "Jockey can't open that path safely."
            return false
        }
        let r = await client.run([command])
        terminal?.markActive()
        guard r.ok else { problem = r.message; return false }
        guard SFTPBatch.isFolder(r.output,folder:target) else {
            problem = (target as NSString).lastPathComponent + " is a file. Select it and use Download."
            return false
        }
        remoteFolder = target
        remoteEntries = FileEntry.sorted(SFTPBatch.listing(r.output,folder:target))
        if !keepProblem { problem = nil }
        return true
    }

    /// A path typed in the server path field: absolute, or ~ for the login folder.
    func goRemote(_ typed: String) async {
        let text = typed.trimmingCharacters(in:.whitespaces)
        let path = text == "~" ? remoteHome : text.hasPrefix("~/") ? FilePath.join(remoteHome,String(text.dropFirst(2))) : text
        guard let target = FilePath.normalized(path) else { problem = "Type a path that starts with / or ~."; return }
        await listRemote(target)
    }

    func makeRemoteFolder(_ name: String) async {
        guard FilePath.validName(name), let line = SFTPBatch.makeFolder(FilePath.join(remoteFolder,name)) else {
            problem = "Use a name without / or control characters."
            return
        }
        await perform("Creating " + name,[line])
        await listRemote(keepProblem:true)
    }

    func renameRemote(_ name: String, to new: String) async {
        guard FilePath.validName(new),
              let line = SFTPBatch.rename(FilePath.join(remoteFolder,name),to:FilePath.join(remoteFolder,new)) else {
            problem = "Use a name without / or control characters."
            return
        }
        await perform("Renaming " + name,[line])
        await listRemote(keepProblem:true)
    }

    /// Deletes files and empty folders on the server.
    func deleteRemote(_ names: [String]) async {
        let entries = remoteEntries.filter { names.contains($0.name) }
        // One batch per item: sftp stops a batch at its first error, and a folder that
        // isn't empty should not keep the other selected items from being deleted.
        var failures: [String] = []
        var folderFailed = false
        for e in entries {
            guard let line = SFTPBatch.remove(FilePath.join(remoteFolder,e.name),folder:e.kind == .folder) else {
                failures.append(e.name); continue
            }
            if await perform("Deleting " + e.name,[line]) {
                failures.append(e.name)
                if e.kind == .folder { folderFailed = true }
            }
        }
        if !failures.isEmpty {
            problem = "Couldn't delete " + failures.joined(separator:", ") + "."
                + (folderFailed ? " Jockey deletes folders on the server only when they are empty." : "")
        }
        await listRemote(keepProblem:true)
    }

    // MARK: Transfers

    /// Copies files and folders on this Mac (from the left pane or Finder) into the server folder.
    func upload(paths: [String]) async {
        let lines = paths.compactMap { SFTPBatch.upload($0,into:remoteFolder) }
        guard lines.count == paths.count, !lines.isEmpty else {
            problem = "A name contains characters Jockey can't send safely."
            return
        }
        await perform("Uploading " + Self.describe(paths.map { ($0 as NSString).lastPathComponent }),lines) { await $0.followUpload(paths) }
        await listRemote(keepProblem:true)
    }

    /// Copies files and folders on the server into the local folder.
    func download(paths: [String]) async {
        let lines = paths.compactMap { SFTPBatch.download($0,into:localFolder) }
        guard lines.count == paths.count, !lines.isEmpty else {
            problem = "A name contains characters Jockey can't receive safely."
            return
        }
        let names = paths.map { ($0 as NSString).lastPathComponent }
        let entries = remoteEntries.filter { paths.contains(FilePath.join(remoteFolder,$0.name)) }
        let plan = DownloadPlan(names:names,into:localFolder)
        await perform("Downloading " + Self.describe(names),lines) { await $0.followDownload(plan,paths:paths,entries:entries) }
        reloadLocal()
    }

    func cancelActivity() { client.cancel() }

    /// Runs a batch, showing `label` meanwhile. Returns true when it failed.
    @discardableResult
    private func perform(_ label: String, _ lines: [String], follow: ((FileBrowser) async -> Void)? = nil) async -> Bool {
        activity = label
        problem = nil
        terminal?.markActive()
        let meter = follow.map { follow in Task { await follow(self) } }
        let r = await client.run(lines)
        meter?.cancel()
        progress = nil
        activity = nil
        terminal?.markActive()
        if !r.ok { problem = Self.explain(r.message,login:host.login) }
        return !r.ok
    }

    /// Updates `progress` twice a second until cancelled.
    private func followUpload(_ paths: [String]) async {
        let plan = await Task.detached(priority:.utility) { UploadPlan(paths:paths) }.value
        guard plan.total > 0 else { return }
        var meter = TransferProgress(total:plan.total)
        while !Task.isCancelled {
            if let done = plan.done(client.openFiles()) {
                meter.update(done,at:ProcessInfo.processInfo.systemUptime)
                progress = meter
            }
            try? await Task.sleep(nanoseconds:500_000_000)
        }
    }

    /// Updates `progress` twice a second until cancelled. The size of plain files is already
    /// listed; folders are listed on the server while the download runs.
    private func followDownload(_ plan: DownloadPlan, paths: [String], entries: [FileEntry]) async {
        let files = entries.filter { $0.kind == .file }.reduce(Int64(0)) { $0 + $1.size }
        let folders = entries.filter { $0.kind == .folder }.map(\.name)
        // A link's listed size is its own, not that of the file it points to.
        let known = entries.count == paths.count && !entries.contains { $0.kind == .link }
        var meter = TransferProgress(total:known && folders.isEmpty ? files : nil)
        var sizing: Task<Void,Never>?
        var measured: Int64?
        if known && !folders.isEmpty {
            let targets = paths.filter { folders.contains(($0 as NSString).lastPathComponent) }
            let client = self.client
            sizing = Task { measured = await DownloadPlan.size(ofFolders:targets,client:client).map { $0 + files } }
        }
        defer { sizing?.cancel() }
        while !Task.isCancelled {
            let done = await Task.detached(priority:.utility) { plan.done() }.value
            guard !Task.isCancelled else { return }
            if meter.total == nil { meter.total = measured }
            meter.update(done,at:ProcessInfo.processInfo.systemUptime)
            if done > 0 { progress = meter }
            try? await Task.sleep(nanoseconds:500_000_000)
        }
    }

    /// Adds what a server refusal means for the person.
    static func explain(_ message: String, login: String) -> String {
        guard message.localizedCaseInsensitiveContains("Permission denied") else { return message }
        let who = login.isEmpty ? "Your login" : "Your login (" + login + ")"
        return message + " — " + who + " can't write there. Choose a folder you own, such as your home folder (the house button)."
    }

    static func describe(_ names: [String]) -> String {
        names.count == 1 ? names[0] : String(names.count) + " items"
    }

    // MARK: This Mac

    func reloadLocal() {
        do {
            localEntries = FileEntry.sorted(try LocalFiles.list(localFolder))
        } catch {
            problem = "Can't open " + localFolder + ": " + error.localizedDescription
        }
    }

    func goLocal(_ typed: String) {
        let text = typed.trimmingCharacters(in:.whitespaces)
        guard let path = FilePath.normalized((text as NSString).expandingTildeInPath) else {
            problem = "Type a path that starts with / or ~."
            return
        }
        openLocal(path)
    }

    func openLocal(_ path: String) {
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath:path,isDirectory:&isFolder), isFolder.boolValue else {
            problem = (path as NSString).lastPathComponent + " is not a folder."
            return
        }
        do {
            localEntries = FileEntry.sorted(try LocalFiles.list(path))
            localFolder = path
            problem = nil
            UserDefaults.standard.set(path,forKey:Self.localFolderKey)
        } catch {
            problem = "Can't open " + path + ": " + error.localizedDescription
        }
    }

    func makeLocalFolder(_ name: String) {
        guard FilePath.validName(name) else { problem = "Use a name without / or control characters."; return }
        do {
            try FileManager.default.createDirectory(atPath:FilePath.join(localFolder,name),withIntermediateDirectories:false)
            problem = nil
            reloadLocal()
        } catch { problem = error.localizedDescription }
    }

    func renameLocal(_ name: String, to new: String) {
        guard FilePath.validName(new) else { problem = "Use a name without / or control characters."; return }
        do {
            try FileManager.default.moveItem(atPath:FilePath.join(localFolder,name),toPath:FilePath.join(localFolder,new))
            problem = nil
            reloadLocal()
        } catch { problem = error.localizedDescription }
    }

    /// Moves items on this Mac to the Trash, so a mistake can be undone in Finder.
    func trashLocal(_ names: [String]) {
        problem = nil
        for name in names {
            do { try FileManager.default.trashItem(at:URL(fileURLWithPath:FilePath.join(localFolder,name)),resultingItemURL:nil) }
            catch { problem = error.localizedDescription }
        }
        reloadLocal()
    }

    nonisolated static func exitStatus(_ executable: String, _ arguments: [String]) async -> Int32 {
        await withCheckedContinuation { done in
            let p = Process()
            p.executableURL = URL(fileURLWithPath:executable)
            p.arguments = arguments
            p.standardInput = FileHandle.nullDevice
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            p.terminationHandler = { done.resume(returning:$0.terminationStatus) }
            do { try p.run() } catch { done.resume(returning:-1) }
        }
    }
}
