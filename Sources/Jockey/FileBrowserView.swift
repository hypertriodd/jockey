import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// A row dragged from a file browser pane. Registered for this process only, so dropping
/// it on Finder or another app does nothing (it can't move or copy files by accident).
struct FileDrag: Codable, Equatable {
    static let type = UTType(exportedAs:"local.cove.ssh.file-entry")
    let browser: UUID
    let remote: Bool
    let path: String

    func provider() -> NSItemProvider {
        let provider = NSItemProvider()
        let data = (try? JSONEncoder().encode(self)) ?? Data()
        provider.registerDataRepresentation(forTypeIdentifier:Self.type.identifier,visibility:.ownProcess) { done in
            done(data,nil)
            return nil
        }
        provider.suggestedName = (path as NSString).lastPathComponent
        return provider
    }

    /// Reads dropped rows and, from Finder, file URLs.
    static func load(_ providers: [NSItemProvider]) async -> (drags: [FileDrag], files: [URL]) {
        var drags: [FileDrag] = []
        var files: [URL] = []
        for p in providers {
            if p.hasItemConformingToTypeIdentifier(type.identifier) {
                let data: Data? = await withCheckedContinuation { done in
                    _ = p.loadDataRepresentation(forTypeIdentifier:type.identifier) { data,_ in done.resume(returning:data) }
                }
                if let data, let drag = try? JSONDecoder().decode(FileDrag.self,from:data) { drags.append(drag) }
            } else if p.canLoadObject(ofClass:URL.self) {
                let url: URL? = await withCheckedContinuation { done in
                    _ = p.loadObject(ofClass:URL.self) { url,_ in done.resume(returning:url) }
                }
                if let url, url.isFileURL { files.append(url) }
            }
        }
        return (drags,files)
    }
}

/// This Mac on the left, the server on the right.
@MainActor
struct FileBrowserView: View {
    enum Side { case local, remote }
    struct NamePrompt: Identifiable {
        let id = UUID()
        let side: Side
        let renaming: String?
    }
    struct Replace: Identifiable {
        let id = UUID()
        let upload: Bool
        let paths: [String]
        let clashes: [String]
    }

    @ObservedObject var browser: FileBrowser
    let session: Session
    let palette: WorkPalette
    let reconnect: () -> Void
    let close: () -> Void
    @AppStorage("files.showHidden") private var showHidden = false
    @State private var localSelection = Set<String>()
    @State private var remoteSelection = Set<String>()
    @State private var prompt: NamePrompt?
    @State private var promptText = ""
    @State private var replacing: Replace?
    @State private var deleting: [String]?

    private var ready: Bool { browser.link == .ready }
    private var idle: Bool { browser.activity == nil }

    var body: some View {
        VStack(spacing:0) {
            header
            Rectangle().fill(palette.text.opacity(0.08)).frame(height:1)
            // Each side gets exactly half: tables otherwise ask for their ideal width and
            // push the row past the window, clipping both edges.
            GeometryReader { geo in
                let half = max(0,(geo.size.width - 1) / 2)
                HStack(spacing:0) {
                    localPane
                        .frame(width:half)
                    Rectangle().fill(palette.text.opacity(0.08)).frame(width:1)
                    remoteSide.frame(width:half)
                }
            }
            Rectangle().fill(palette.text.opacity(0.08)).frame(height:1)
            statusBar
        }
        .background(palette.base)
        .alert(prompt?.renaming == nil ? "New folder" : "Rename",isPresented:Binding(get:{ prompt != nil },set:{ if !$0 { prompt = nil } }),presenting:prompt) { p in
            TextField("Name",text:$promptText)
            Button(p.renaming == nil ? "Create" : "Rename") { commitName(p) }
            Button("Cancel",role:.cancel) {}
        } message: { p in
            Text(p.side == .local ? "In " + browser.localFolder : "On the server, in " + browser.remoteFolder)
        }
        .alert("Replace existing items?",isPresented:Binding(get:{ replacing != nil },set:{ if !$0 { replacing = nil } }),presenting:replacing) { r in
            Button("Replace",role:.destructive) { run(r.upload,r.paths) }
            Button("Cancel",role:.cancel) {}
        } message: { r in
            Text(r.clashes.prefix(5).joined(separator:", ") + (r.clashes.count > 5 ? " and " + String(r.clashes.count - 5) + " more" : "")
                 + (r.upload ? " already exist on the server." : " already exist on this Mac.")
                 + " Files are overwritten; folders are merged.")
        }
        .alert("Delete from the server?",isPresented:Binding(get:{ deleting != nil },set:{ if !$0 { deleting = nil } }),presenting:deleting) { names in
            Button("Delete",role:.destructive) { Task { await browser.deleteRemote(names); remoteSelection = [] } }
            Button("Cancel",role:.cancel) {}
        } message: { names in
            Text(FileBrowser.describe(names) + " will be deleted permanently. Folders must be empty.")
        }
    }

    // MARK: Parts

    private var header: some View {
        HStack(spacing:12) {
            Image(systemName:"server.rack").font(.title2).foregroundColor(palette.ink)
                .frame(width:40,height:40).background(palette.accent,in:RoundedRectangle(cornerRadius:9))
            VStack(alignment:.leading,spacing:3) {
                Text(browser.host.title).font(.headline).lineLimit(1)
                Text("SFTP · " + (browser.host.login.isEmpty ? "" : browser.host.login + "@") + browser.host.address + ":" + browser.host.port)
                    .font(.caption).foregroundColor(palette.secondary).lineLimit(1).truncationMode(.middle)
            }.layoutPriority(-1)
            Spacer(minLength:8)
            switch browser.link {
            case .connecting:
                ProgressView().controlSize(.small)
                Text("Signing in…").foregroundColor(palette.secondary)
            case .ready:
                Circle().fill(Color.green).frame(width:8,height:8)
                Text("Connected").foregroundColor(palette.secondary)
            case .ended:
                Circle().fill(palette.warning).frame(width:8,height:8)
                Text("Disconnected").foregroundColor(palette.secondary)
            }
            Button { showHidden.toggle() } label: {
                Image(systemName:showHidden ? "eye" : "eye.slash")
            }.buttonStyle(.borderless).help(showHidden ? "Hide hidden files" : "Show hidden files")
            Button("Close",action:close)
        }.padding(.horizontal,16).padding(.vertical,10)
    }

    private var localPane: some View {
        FilePane(title:"This Mac",symbol:"laptopcomputer",path:browser.localFolder,
                 entries:browser.localEntries,selection:$localSelection,showHidden:showHidden,palette:palette,
                 transfer:("Upload","arrow.right",ready && idle),
                 actions:localActions,
                 drag:{ FileDrag(browser:browser.id,remote:false,path:FilePath.join(browser.localFolder,$0.name)).provider() },
                 dropTypes:[FileDrag.type],
                 drop:{ drop($0,toRemote:false) })
    }

    @ViewBuilder private var remoteSide: some View {
        if browser.link == .ready {
            FilePane(title:"Server",symbol:"server.rack",path:browser.remoteFolder,
                     entries:browser.remoteEntries,selection:$remoteSelection,showHidden:showHidden,palette:palette,
                     transfer:("Download","arrow.left",idle),
                     actions:remoteActions,
                     drag:{ FileDrag(browser:browser.id,remote:true,path:FilePath.join(browser.remoteFolder,$0.name)).provider() },
                     dropTypes:[FileDrag.type,.fileURL],
                     drop:{ drop($0,toRemote:true) })
        } else {
            VStack(alignment:.leading,spacing:10) {
                if browser.link == .connecting {
                    Text("Sign in to " + browser.host.title).font(.headline)
                    Text("Answer any prompt below. This one login is used for every listing and transfer in this tab.")
                        .font(.callout).foregroundColor(palette.secondary).fixedSize(horizontal:false,vertical:true)
                } else {
                    Text("Not connected").font(.headline)
                    Text("The login ended. Any message from SSH is shown below.")
                        .font(.callout).foregroundColor(palette.secondary)
                    HStack {
                        Button("Connect again",action:reconnect).buttonStyle(PaletteButton(palette:palette))
                        Button("Close",action:close)
                    }
                }
                Console(session:session)
                    .clipShape(RoundedRectangle(cornerRadius:8))
                    .overlay(RoundedRectangle(cornerRadius:8).stroke(palette.text.opacity(0.1)))
            }.padding(16).frame(maxWidth:.infinity,maxHeight:.infinity)
        }
    }

    private var statusBar: some View {
        HStack(spacing:8) {
            if let activity = browser.activity {
                ProgressView().controlSize(.small)
                Text(activity + "…").lineLimit(1).truncationMode(.middle)
                Spacer()
                if let progress = browser.progress {
                    if let fraction = progress.fraction { ProgressView(value:fraction).frame(width:140) }
                    Text(progress.text).monospacedDigit().foregroundColor(palette.secondary).lineLimit(1).layoutPriority(1)
                }
                Button("Cancel") { browser.cancelActivity() }
            } else if let problem = browser.problem {
                Image(systemName:"exclamationmark.triangle").foregroundColor(palette.warning)
                Text(problem).lineLimit(2).textSelection(.enabled)
                Spacer()
                Button { browser.problem = nil } label: { Image(systemName:"xmark") }.buttonStyle(.borderless).help("Dismiss")
            } else {
                Text(summary).foregroundColor(palette.secondary)
                Spacer()
            }
        }.font(.callout).padding(.horizontal,16).padding(.vertical,7).frame(minHeight:34)
    }

    private var summary: String {
        let local = browser.localEntries.filter { showHidden || !$0.hidden }.count
        let remote = browser.remoteEntries.filter { showHidden || !$0.hidden }.count
        return String(local) + " items on this Mac" + (ready ? " · " + String(remote) + " on the server" : "")
            + " · Double-click a folder to open it, or drag items between the sides"
    }

    // MARK: Actions

    private var localActions: FilePane.Actions {
        FilePane.Actions(
            open:{ e in browser.openLocal(FilePath.join(browser.localFolder,e.name)) },
            up:{ browser.openLocal(FilePath.parent(browser.localFolder)) },
            home:{ browser.openLocal(NSHomeDirectory()) },
            go:{ browser.goLocal($0) },
            refresh:{ browser.reloadLocal() },
            newFolder:{ promptText = ""; prompt = NamePrompt(side:.local,renaming:nil) },
            rename:{ promptText = $0; prompt = NamePrompt(side:.local,renaming:$0) },
            delete:{ browser.trashLocal($0); localSelection = [] },
            deleteLabel:"Move to Trash",
            transfer:{ names in transfer(upload:true,names.map { FilePath.join(browser.localFolder,$0) }) },
            reveal:{ names in
                NSWorkspace.shared.activateFileViewerSelecting(names.map { URL(fileURLWithPath:FilePath.join(browser.localFolder,$0)) })
            })
    }

    private var remoteActions: FilePane.Actions {
        FilePane.Actions(
            open:{ e in Task { await browser.listRemote(FilePath.join(browser.remoteFolder,e.name)) } },
            up:{ Task { await browser.listRemote(FilePath.parent(browser.remoteFolder)) } },
            home:{ Task { await browser.listRemote(browser.remoteHome) } },
            go:{ text in Task { await browser.goRemote(text) } },
            refresh:{ Task { await browser.listRemote() } },
            newFolder:{ promptText = ""; prompt = NamePrompt(side:.remote,renaming:nil) },
            rename:{ promptText = $0; prompt = NamePrompt(side:.remote,renaming:$0) },
            delete:{ deleting = $0 },
            deleteLabel:"Delete…",
            transfer:{ names in transfer(upload:false,names.map { FilePath.join(browser.remoteFolder,$0) }) },
            reveal:nil)
    }

    /// Copies `paths` (on this Mac for uploads, on the server for downloads) into the
    /// other pane's folder, asking first when names already exist there.
    private func transfer(upload: Bool, _ paths: [String]) {
        guard !paths.isEmpty, ready, idle else { return }
        let existing = Set((upload ? browser.remoteEntries : browser.localEntries).map(\.name))
        let clashes = paths.map { ($0 as NSString).lastPathComponent }.filter { existing.contains($0) }
        if clashes.isEmpty { run(upload,paths) }
        else { replacing = Replace(upload:upload,paths:paths,clashes:clashes) }
    }

    private func run(_ upload: Bool, _ paths: [String]) {
        Task {
            if upload { await browser.upload(paths:paths) } else { await browser.download(paths:paths) }
        }
    }

    /// A drop on a pane copies into the folder that pane shows. Rows from the same pane, or
    /// from another tab's browser, are ignored.
    private func drop(_ providers: [NSItemProvider], toRemote: Bool) -> Bool {
        guard ready else { browser.problem = "Wait until the server is connected, then drop again."; return false }
        guard idle else { browser.problem = "Wait for the current transfer to finish, then drop again."; return false }
        let id = browser.id
        Task {
            let (drags,files) = await FileDrag.load(providers)
            var paths = drags.filter { $0.browser == id && $0.remote != toRemote }.map(\.path)
            if toRemote { paths += files.map { $0.standardizedFileURL.path } }
            transfer(upload:toRemote,paths)
        }
        return true
    }

    private func commitName(_ p: NamePrompt) {
        let name = promptText.trimmingCharacters(in:.whitespaces)
        switch (p.side,p.renaming) {
        case (.local,nil): browser.makeLocalFolder(name)
        case (.local,let old?): if name != old { browser.renameLocal(old,to:name) }
        case (.remote,nil): Task { await browser.makeRemoteFolder(name) }
        case (.remote,let old?): if name != old { Task { await browser.renameRemote(old,to:name) } }
        }
    }
}

/// One side of the browser: a path bar and a sortable list.
@MainActor
struct FilePane: View {
    struct Actions {
        let open: (FileEntry) -> Void
        let up: () -> Void
        let home: () -> Void
        let go: (String) -> Void
        let refresh: () -> Void
        let newFolder: () -> Void
        let rename: (String) -> Void
        let delete: ([String]) -> Void
        let deleteLabel: String
        let transfer: ([String]) -> Void
        let reveal: (([String]) -> Void)?
    }
    let title: String
    let symbol: String
    let path: String
    let entries: [FileEntry]
    @Binding var selection: Set<String>
    let showHidden: Bool
    let palette: WorkPalette
    /// Label, symbol and whether the transfer button is enabled.
    let transfer: (String,String,Bool)
    let actions: Actions
    let drag: (FileEntry) -> NSItemProvider
    let dropTypes: [UTType]
    let drop: ([NSItemProvider]) -> Bool
    @State private var targeted = false
    @State private var typed = ""

    private var visible: [FileEntry] { entries.filter { showHidden || !$0.hidden } }
    private var chosen: [String] { visible.map(\.name).filter { selection.contains($0) } }

    var body: some View {
        VStack(spacing:0) {
            HStack(spacing:8) {
                Label(title,systemImage:symbol).font(.headline).lineLimit(1)
                Spacer(minLength:8)
                Button { actions.transfer(chosen) } label: {
                    if transfer.1 == "arrow.left" { Label(transfer.0,systemImage:transfer.1) }
                    else { HStack(spacing:4) { Text(transfer.0); Image(systemName:transfer.1) } }
                }
                .buttonStyle(PaletteButton(palette:palette))
                .disabled(!transfer.2 || chosen.isEmpty)
                .help(transfer.0 + " the selected items")
            }.padding(.horizontal,12).padding(.top,10).padding(.bottom,6)
            HStack(spacing:6) {
                Button(action:actions.up) { Image(systemName:"chevron.up") }.help("Enclosing folder").disabled(path == "/")
                Button(action:actions.home) { Image(systemName:"house") }.help("Home folder")
                TextField("Path",text:$typed).textFieldStyle(.roundedBorder).frame(minWidth:60)
                    .onSubmit { actions.go(typed) }
                Button(action:actions.refresh) { Image(systemName:"arrow.clockwise") }.help("Refresh")
                Button(action:actions.newFolder) { Image(systemName:"folder.badge.plus") }.help("New folder")
            }.buttonStyle(.borderless).padding(.horizontal,12).padding(.bottom,8)
            Table(of:FileEntry.self,selection:$selection) {
                TableColumn("Name") { e in
                    HStack(spacing:6) {
                        Image(systemName:e.kind == .folder ? "folder.fill" : e.kind == .link ? "arrowshape.turn.up.right" : "doc")
                            .foregroundColor(e.kind == .file ? palette.secondary : palette.accent)
                            .frame(width:16)
                        Text(e.name).lineLimit(1).truncationMode(.middle)
                    }
                }.width(min:100)
                TableColumn("Size") { e in
                    Text(e.kind == .folder ? "—" : ByteCountFormatter.string(fromByteCount:e.size,countStyle:.file))
                        .monospacedDigit().foregroundColor(palette.secondary)
                }.width(min:50,ideal:70,max:90)
                TableColumn("Modified") { e in
                    Text(e.modified.map { $0.formatted(date:.numeric,time:.shortened) } ?? "")
                        .foregroundColor(palette.secondary).lineLimit(1)
                }.width(min:90,ideal:130,max:160)
            } rows: {
                ForEach(visible) { e in TableRow(e).itemProvider { drag(e) } }
            }
            .contextMenu(forSelectionType:String.self) { ids in
                let names = visible.map(\.name).filter { ids.contains($0) }
                if names.isEmpty {
                    Button("New folder…",action:actions.newFolder)
                    Button("Refresh",action:actions.refresh)
                } else {
                    Button(transfer.0) { actions.transfer(names) }.disabled(!transfer.2)
                    if names.count == 1, let e = visible.first(where:{ $0.name == names[0] }), e.kind != .file {
                        Button("Open") { actions.open(e) }
                    }
                    if names.count == 1 { Button("Rename…") { actions.rename(names[0]) } }
                    if let reveal = actions.reveal { Button("Show in Finder") { reveal(names) } }
                    Divider()
                    Button(actions.deleteLabel,role:.destructive) { actions.delete(names) }
                }
            } primaryAction: { ids in
                if ids.count == 1, let e = visible.first(where:{ ids.contains($0.name) }), e.kind != .file { actions.open(e) }
            }
            .onDeleteCommand { if !chosen.isEmpty { actions.delete(chosen) } }
            .scrollContentBackground(.hidden)
        }
        .frame(maxWidth:.infinity,maxHeight:.infinity)
        .onDrop(of:dropTypes,isTargeted:$targeted) { drop($0) }
        .overlay(RoundedRectangle(cornerRadius:6).stroke(palette.accent,lineWidth:2).opacity(targeted ? 1 : 0).padding(2))
        .onAppear { typed = path }
        .onChange(of:path) { p in typed = p; selection = [] }
    }
}
