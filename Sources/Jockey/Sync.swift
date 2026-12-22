import SwiftUI
import AppKit

struct Revision: Codable, Equatable {
    let id: UUID
    let counter: UInt64
    let author: UUID
    let profile: Profile?
    init(_ host: Profile, counter: UInt64, author: UUID, deleted: Bool = false) {
        var clean = host
        clean.key = ""
        id = host.id
        self.counter = counter
        self.author = author
        profile = deleted ? nil : clean
    }
    var valid: Bool {
        guard counter > 0 && counter < UInt64.max / 2 else { return false }
        guard let p = profile else { return true }
        return p.id == id && p.valid && p.key.isEmpty
    }
}

struct DirectoryState: Codable {
    var device = UUID()
    var records = [UUID:Revision]()
    var keys = [UUID:String]()
    func validated() throws -> Self {
        guard records.allSatisfy({ $0.key == $0.value.id && $0.value.valid }) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return self
    }
    var hosts: [Profile] {
        records.values.compactMap { r in
            guard var h = r.profile else { return nil }
            h.key = keys[h.id] ?? ""
            return h
        }
    }
    mutating func edit(_ h: Profile, deleted: Bool = false) {
        let next = (records[h.id]?.counter ?? 0) + 1
        records[h.id] = Revision(h,counter:next,author:device,deleted:deleted)
        keys[h.id] = deleted || h.key.isEmpty ? nil : h.key
    }
    mutating func merge(_ changes: [Revision]) {
        for r in changes where r.valid {
            let old = records[r.id]
            if let o = old {
                if o.counter > r.counter || (o.counter == r.counter && o.author.uuidString >= r.author.uuidString) { continue }
            }
            if old?.profile?.address != r.profile?.address || old?.profile?.port != r.profile?.port || old?.profile?.login != r.profile?.login {
                keys[r.id] = nil
            }
            records[r.id] = r
        }
    }
}

actor FolderExchange {
    private let byteLimit: Int
    init(byteLimit: Int = 64 * 1024 * 1024) {
        self.byteLimit = byteLimit
    }
    func exchange(folder: URL, state: DirectoryState) throws -> [Revision] {
        var combined = try state.validated()
        var remaining = byteLimit
        let fm = FileManager.default
        let files = try fm.contentsOfDirectory(at:folder,includingPropertiesForKeys:nil)
        let target = folder.appendingPathComponent("Cove-" + state.device.uuidString + ".json")
        var incoming = [Revision]()
        var previous: Data?
        for file in files where file.lastPathComponent.hasPrefix("Cove-") && file.pathExtension == "json" {
            let fd = open(file.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
            guard fd >= 0 else { throw CocoaError(.fileReadUnknown) }
            let handle = FileHandle(fileDescriptor:fd,closeOnDealloc:true)
            defer { try? handle.close() }
            var info = stat()
            guard fstat(fd,&info) == 0, (info.st_mode & S_IFMT) == S_IFREG,
                  info.st_size < 16777216, info.st_size <= remaining else {
                throw CocoaError(.fileReadCorruptFile)
            }
            let bytes = try handle.read(upToCount:Int(info.st_size) + 1) ?? Data()
            guard bytes.count == info.st_size else { throw CocoaError(.fileReadCorruptFile) }
            remaining -= bytes.count
            let rows = try JSONDecoder().decode([Revision].self,from:bytes)
            guard rows.allSatisfy({ $0.valid }) else { throw CocoaError(.fileReadCorruptFile) }
            if file.lastPathComponent == target.lastPathComponent { previous = bytes }
            incoming += rows
        }
        combined.merge(incoming)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let payload = try encoder.encode(combined.records.values.sorted { $0.id.uuidString < $1.id.uuidString })
        guard payload.count < 16777216 else { throw CocoaError(.fileWriteOutOfSpace) }
        if previous != payload { try payload.write(to:target, options:.atomic) }
        return incoming
    }
}

@MainActor
final class HostBook: ObservableObject {
    @Published private(set) var state = DirectoryState()
    @Published private(set) var path = ""
    @Published private(set) var status = "Local only"
    @Published private(set) var busy = false
    @Published private(set) var failed = false
    private let folder = FolderExchange()
    private let defaults: UserDefaults
    private var readable = true
    private var pending = false
    private let storage = "directory.v3"
    private let location = "privateSync.v3"
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        do {
            if let bytes = defaults.data(forKey:storage) {
                state = try JSONDecoder().decode(DirectoryState.self,from:bytes).validated()
            } else {
                if let bytes = defaults.data(forKey:"directory.v2") {
                    state = try JSONDecoder().decode(DirectoryState.self,from:bytes).validated()
                } else if let bytes = defaults.data(forKey:"profiles.v1"), !bytes.isEmpty {
                    for h in try JSONDecoder().decode([Profile].self,from:bytes) {
                        guard h.valid else { throw CocoaError(.fileReadCorruptFile) }
                        state.edit(h)
                    }
                }
                if let bytes = defaults.data(forKey:"team.directory.v2") {
                    let previous = try JSONDecoder().decode(DirectoryState.self,from:bytes).validated()
                    var aliases = [String:String]()
                    for var h in previous.hosts {
                        let original = h.id.uuidString
                        if state.records[h.id] != nil { h.id = UUID() }
                        aliases[h.id.uuidString] = original
                        state.edit(h)
                    }
                    defaults.set(aliases,forKey:"legacyCredentialIDs")
                }
                state.device = UUID()
            }
            path = defaults.string(forKey:location) ?? ""
            persist()
        } catch {
            state = DirectoryState()
            readable = false
            failed = true
            status = "Cannot read local hosts"
        }
    }
    private func persist() {
        guard readable, let bytes = try? JSONEncoder().encode(state) else { return }
        defaults.set(bytes,forKey:storage)
    }
    func edit(_ h: Profile, deleted: Bool = false) {
        guard readable else { return }
        state.edit(h,deleted:deleted)
        persist()
        refresh()
    }
    func choose() {
        guard readable, !busy else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Enable sync"
        // Short: macOS sizes the panel to fit this on one line, and the long version made
        // it wider than the screen.
        panel.message = "Choose a private folder in iCloud Drive, Dropbox or OneDrive. Host details sync as readable JSON; passwords and keys stay on this Mac."
        // A sheet on Jockey's window takes the window's width instead of its own.
        if let window = NSApp.keyWindow ?? NSApp.mainWindow {
            panel.beginSheetModal(for:window) { [weak self] result in
                guard result == .OK, let url = panel.url else { return }
                self?.use(url)
            }
        } else if panel.runModal() == .OK, let url = panel.url {
            use(url)
        }
    }
    private func use(_ url: URL) {
        let selected = url.resolvingSymlinksInPath().standardizedFileURL.path
        if let old = defaults.string(forKey:"team.syncFolder") ?? defaults.string(forKey:"team.bound"),
           URL(fileURLWithPath:old).resolvingSymlinksInPath().path.lowercased() == selected.lowercased() {
            let alert = NSAlert()
            alert.messageText = "Choose a new private folder for the combined host list."
            alert.runModal()
            return
        }
        path = selected
        defaults.set(path,forKey:location)
        refresh()
    }
    func stop() {
        guard !busy else { return }
        defaults.removeObject(forKey:location)
        path = ""
        failed = false
        status = "Local only"
    }
    func refresh() {
        guard readable, !path.isEmpty else { return }
        if busy { pending = true; return }
        busy = true
        let url = URL(fileURLWithPath:path,isDirectory:true)
        let snapshot = state
        Task {
            do {
                let changes = try await folder.exchange(folder:url,state:snapshot)
                state.merge(changes)
                persist()
                failed = false
                status = "Folder checked " + Date().formatted(date:.omitted,time:.shortened)
            } catch {
                failed = true
                status = "Sync failed · retry"
            }
            busy = false
            if pending { pending = false; refresh() }
        }
    }
}
