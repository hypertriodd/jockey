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
    /// When the folder was last read and written, shown in the sync menu.
    @Published private(set) var lastChecked: Date?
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
    var canChoose: Bool { readable && !busy }
    /// Creates `name` inside a cloud folder (or uses it if it exists) and syncs there.
    func enable(in cloud: URL, name: String) -> String? {
        guard canChoose else { return "Jockey is busy. Try again in a moment." }
        guard FilePath.validName(name) else { return "Use a folder name without / or control characters." }
        let target = cloud.appendingPathComponent(name,isDirectory:true)
        do {
            try FileManager.default.createDirectory(at:target,withIntermediateDirectories:true)
        } catch { return "Couldn't create " + name + ": " + error.localizedDescription }
        use(target)
        return nil
    }
    /// The system folder picker, for a location `SyncLocation.found` doesn't list.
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
        // Ask for a compact size: macOS raises it to its own minimum, and otherwise reuses
        // a remembered width (once wider than the screen).
        panel.setContentSize(NSSize(width:760,height:460))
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
                status = "Folder is synced"
                lastChecked = Date()
            } catch {
                failed = true
                status = "Sync failed · retry"
            }
            busy = false
            if pending { pending = false; refresh() }
        }
    }
}

/// A synced cloud folder found on this Mac.
struct SyncLocation: Identifiable, Hashable {
    let url: URL
    let name: String
    let symbol: String
    var id: String { url.path }

    /// iCloud Drive, and the providers macOS mounts in ~/Library/CloudStorage (OneDrive,
    /// Dropbox, Google Drive, Box). OneDrive "Shared Libraries" is left out: its top level
    /// lists libraries and usually can't hold a new folder.
    static func found(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [SyncLocation] {
        let files = FileManager.default
        var list: [SyncLocation] = []
        let iCloud = home.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs")
        if files.fileExists(atPath:iCloud.path) { list.append(SyncLocation(url:iCloud,name:"iCloud Drive",symbol:"icloud")) }
        let storage = home.appendingPathComponent("Library/CloudStorage")
        let entries = (try? files.contentsOfDirectory(atPath:storage.path)) ?? []
        for entry in entries.sorted() where !entry.hasPrefix(".") && !entry.hasPrefix("iCloudDrive")
            && !entry.replacingOccurrences(of:" ",with:"").lowercased().contains("sharedlibraries") {
            let url = storage.appendingPathComponent(entry)
            var folder: ObjCBool = false
            guard files.fileExists(atPath:url.path,isDirectory:&folder), folder.boolValue else { continue }
            list.append(SyncLocation(url:url,name:label(entry),symbol:"cloud"))
        }
        let dropbox = home.appendingPathComponent("Dropbox")
        if !list.contains(where:{ $0.name.hasPrefix("Dropbox") }), files.fileExists(atPath:dropbox.path) {
            list.append(SyncLocation(url:dropbox,name:"Dropbox",symbol:"shippingbox"))
        }
        return list
    }

    /// `OneDrive-Company` → `OneDrive · Company`, `GoogleDrive-me@x.com` → `Google Drive · me@x.com`.
    static func label(_ entry: String) -> String {
        let parts = entry.split(separator:"-",maxSplits:1).map(String.init)
        let provider = parts[0] == "GoogleDrive" ? "Google Drive" : parts[0]
        return parts.count > 1 && !parts[1].isEmpty ? provider + " · " + parts[1] : provider
    }
}

/// A compact dialog for turning on folder sync.
struct SyncSetup: View {
    @AppStorage("appearance.palette") private var palette: WorkPalette = .blueGrey
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var book: HostBook
    @State private var locations: [SyncLocation] = []
    @State private var chosen: SyncLocation?
    @State private var name = "Jockey"
    @State private var problem = ""

    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            Text("Folder sync").font(.title2.bold())
            Text("Share your saved hosts with your other Macs through a cloud folder. Addresses, usernames, ports and groups are stored there as readable text. Passwords and keys stay on each Mac.")
                .foregroundColor(palette.secondary).fixedSize(horizontal:false,vertical:true)
            if locations.isEmpty {
                Text("No iCloud Drive, OneDrive, Dropbox or Google Drive folder was found. Use Other folder… to pick one.")
                    .foregroundColor(palette.warning).fixedSize(horizontal:false,vertical:true)
            } else {
                VStack(spacing:6) {
                    ForEach(locations) { place in
                        Button { chosen = place } label: {
                            HStack(spacing:10) {
                                Image(systemName:place.symbol).frame(width:20).foregroundColor(palette.accent)
                                Text(place.name).lineLimit(1).truncationMode(.middle)
                                Spacer()
                                if chosen == place { Image(systemName:"checkmark").foregroundColor(palette.accent) }
                            }
                            .padding(.horizontal,12).padding(.vertical,9)
                            .background(chosen == place ? palette.accent.opacity(0.18) : palette.panel,in:RoundedRectangle(cornerRadius:8))
                            .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
                HStack {
                    Text("Folder name")
                    TextField("Jockey",text:$name).textFieldStyle(.roundedBorder).frame(width:180)
                }
                Text(chosen.map { "Uses " + $0.name + " › " + name + ". Choose the same place on your other Macs." } ?? "Choose where to keep the host list.")
                    .font(.callout).foregroundColor(palette.secondary).fixedSize(horizontal:false,vertical:true)
            }
            if !problem.isEmpty { Text(problem).foregroundColor(palette.warning).fixedSize(horizontal:false,vertical:true) }
            HStack {
                Button("Other folder…") { dismiss(); DispatchQueue.main.async { book.choose() } }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Enable sync") {
                    guard let chosen else { return }
                    if let issue = book.enable(in:chosen.url,name:name.trimmingCharacters(in:.whitespaces)) { problem = issue }
                    else { dismiss() }
                }
                .buttonStyle(PaletteButton(palette:palette)).keyboardShortcut(.defaultAction)
                .disabled(chosen == nil || !FilePath.validName(name.trimmingCharacters(in:.whitespaces)) || !book.canChoose)
            }
        }
        .padding(22).frame(width:460).paletteSheet(palette)
        .onAppear {
            locations = SyncLocation.found()
            chosen = locations.first
        }
    }
}
