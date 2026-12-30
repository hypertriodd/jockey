import SwiftUI
import AppKit
import SwiftTerm

@MainActor
final class Session: Identifiable {
    let chat = SessionChat()
    let id = UUID()
    let title: String
    let isSSH: Bool
    let isSerial: Bool
    /// SSH, SFTP and SCP tabs close after the idle limit; local shells and serial consoles stay open.
    let closesWhenIdle: Bool
    let transfer: FileTransfer?
    /// Set for two-pane file browser tabs, whose terminal only shows the login.
    let browser: FileBrowser?
    /// Set for tunnel tabs.
    let tunnel: TunnelRun?
    var tabName: String
    let credential: Credential?
    /// Starts the same shell, SFTP or serial connection again in this terminal.
    /// Nil for transfers, file browsers and tunnels.
    private(set) var restart: (() -> Void)?
    let view: SessionTerminal = {
        let terminal = SessionTerminal(frame:NSRect(x:0,y:0,width:800,height:500))
        WorkPalette.saved.apply(to:terminal)
        return terminal
    }()
    init(device: String, baud: Int, helper: String) {
        transfer = nil
        browser = nil
        tunnel = nil
        isSerial = true
        closesWhenIdle = false
        tabName = device + " · " + String(baud)
        title = device + " · " + String(baud)
        isSSH = false
        credential = nil
        restart = { [unowned self] in view.start(executable:helper,args:[device,String(baud)]) }
        restart?()
    }
    init(transfer job: FileTransfer, arguments: [String]) {
        transfer = job
        browser = nil
        tunnel = nil
        isSerial = false
        closesWhenIdle = true
        isSSH = false
        credential = Credential(host:job.host)
        title = job.method.rawValue + " · " + job.host.title
        tabName = title
        let script = #" "$@"; rc=$?; if [ "$rc" -eq 0 ]; then echo 'Transfer complete.'; else echo "Transfer failed (exit $rc)."; fi; exit "$rc" "#
        armPasswordLogin()
        // Checked here, not in FileTransfer.arguments, which the panel reads while drawing.
        let keepalive = SSHKeepalive.needed(for:job.host)
            ? ["-o","ServerAliveInterval=" + String(SSHKeepalive.interval),"-o","ServerAliveCountMax=" + String(SSHKeepalive.missed)] : []
        view.start(executable:"/bin/sh",args:["-c",script,"Jockey","/usr/bin/scp"] + keepalive + arguments)
    }
    init(tunnels host: Profile) {
        transfer = nil
        browser = nil
        isSerial = false
        // Tunnels carry traffic without terminal output: idle closing would cut them.
        closesWhenIdle = false
        isSSH = false
        credential = Credential(host:host)
        title = "Tunnels · " + host.title
        tabName = title
        tunnel = TunnelRun(host:host)
        tunnel?.terminal = view
        armPasswordLogin()
        view.start(executable:"/usr/bin/ssh",args:tunnel?.loginArguments(keepalive:SSHKeepalive.needed(for:host)) ?? [])
        tunnel?.watch()
    }
    init(browse host: Profile) {
        transfer = nil
        tunnel = nil
        isSerial = false
        closesWhenIdle = true
        isSSH = false
        credential = Credential(host:host)
        title = "Files · " + host.title
        tabName = title
        browser = FileBrowser(host:host)
        browser?.terminal = view
        armPasswordLogin()
        view.start(executable:"/usr/bin/ssh",args:browser?.loginArguments(keepalive:SSHKeepalive.needed(for:host)) ?? [])
        browser?.watch()
    }
    init(_ host: Profile?, sftp: Bool) {
        transfer = nil
        browser = nil
        tunnel = nil
        isSerial = false
        closesWhenIdle = host != nil
        isSSH = host != nil && !sftp
        credential = host.map { Credential(host:$0) }
        title = (sftp ? "SFTP · " : "") + (host?.title ?? "Local shell")
        tabName = title
        restart = { [unowned self] in
            armPasswordLogin()
            view.start(executable: host == nil ? "/bin/zsh" : (sftp ? "/usr/bin/sftp" : "/usr/bin/ssh"),
                       args: host.map { $0.arguments(sftp:sftp,keepalive:SSHKeepalive.needed(for:$0)) } ?? ["-l"])
        }
        restart?()
    }
    /// Answers the first OpenSSH password prompt with the password saved for this host, if any.
    private func armPasswordLogin() {
        guard let credential else { return }
        let h = credential.host
        view.fillPasswordAutomatically(login:h.login,address:h.address) {
            // Touch ID first, and only when a password is saved; read it only after approval.
            guard credential.exists,
                  await PasswordGate.shared.authorize("log in to " + h.login + "@" + h.address + " with the saved password")
            else { return nil }
            return try? credential.read()
        }
    }
}

struct Console: NSViewRepresentable {
    let session: Session
    func makeNSView(context: Context) -> SessionTerminal {
        let v = session.view
        DispatchQueue.main.async { v.window?.makeFirstResponder(v) }
        return v
    }
    func updateNSView(_ view: SessionTerminal, context: Context) {}
}

enum AppVersion {
    /// "Version 1.40", or nil when run outside the app bundle, as in tests.
    static let label = (Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String).map { "Version " + $0 }

    /// The standard About panel, with the icon, version and build number.
    @MainActor static func showAbout() {
        NSApp.activate(ignoringOtherApps:true)
        NSApp.orderFrontStandardAboutPanel(nil)
    }
}

@main
struct JockeyApp: App {
    init() {
        // Typographic quotes and dashes would break commands typed into the script editor.
        for key in ["NSAutomaticQuoteSubstitutionEnabled","NSAutomaticDashSubstitutionEnabled",
                    "NSAutomaticTextReplacementEnabled","NSAutomaticSpellingCorrectionEnabled"] {
            UserDefaults.standard.set(false,forKey:key)
        }
    }
    var body: some Scene {
        // Shown name only; the app bundle stays "Jockey" for Finder, Spotlight and the Dock.
        Window("#Jockey", id:"main") { Workspace().preferredColorScheme(.dark) }
            .defaultSize(width:1080,height:680)
            .commands {
                CommandGroup(replacing: .newItem) {}
                CommandGroup(after: .help) {
                    Button("About Jockey") { AppVersion.showAbout() }
                }
            }
        Settings { JockeySettings().preferredColorScheme(.dark) }
    }
}

/// Jockey ▸ Settings… (⌘,)
struct JockeySettings: View {
    @AppStorage(PasswordGate.settingKey) private var touchID = true
    @AppStorage("session.idleMinutes") private var idleMinutes = IdlePolicy.defaultMinutes
    var body: some View {
        Form {
            Section("Saved passwords") {
                Toggle("Confirm with Touch ID before using a saved password",isOn:$touchID)
                Text("Asked every time Jockey logs in or fills a saved password. Without Touch ID, your Mac password is used.")
                    .font(.callout).foregroundColor(.secondary).fixedSize(horizontal:false,vertical:true)
            }
            Section("Idle sessions") {
                Picker("Close idle SSH, SFTP and SCP tabs after",selection:$idleMinutes) {
                    ForEach(IdlePolicy.choices,id:\.self) { Text(IdlePolicy.label($0)).tag($0) }
                }
            }
            AISettings()
        }.formStyle(.grouped).frame(width:480)
    }
}

@MainActor
struct Workspace: View {
    @AppStorage("appearance.palette") private var palette: WorkPalette = .blueGrey
    @AppStorage("sidebar.visible") private var sidebarVisible = true
    @AppStorage("sidebar.width") private var sidebarWidth = 270.0
    @AppStorage("session.idleMinutes") private var idleMinutes = IdlePolicy.defaultMinutes
    @State private var clock = Date()
    @StateObject private var book = HostBook()
    @State private var files: FileTransfer?
    @State private var query = ""
    @State private var collapsed = Set<String>()
    var groups: [String] { HostSection.names(hosts) }
    func section(_ group: HostSection) -> some View {
        let expanded = !query.isEmpty || !collapsed.contains(group.id)
        return VStack(alignment:.leading,spacing:6) {
            HStack {
                Button {
                    if expanded { collapsed.insert(group.id) } else { collapsed.remove(group.id) }
                } label: {
                    HStack {
                        Image(systemName:expanded ? "chevron.down" : "chevron.right")
                        Image(systemName:"folder")
                        Text(group.id.isEmpty ? "Ungrouped" : group.id).lineLimit(1)
                        Spacer()
                        Text(String(group.hosts.count)).monospacedDigit()
                    }.font(.callout.bold()).contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(!query.isEmpty)
                Button { draft = Profile(group:group.id) } label: { Image(systemName:"plus") }
                    .buttonStyle(.plain).help("Add host in this group")
            }.padding(.vertical,4)
            if expanded { ForEach(group.hosts) { h in row(h) } }
        }
    }
    @State private var draft: Profile?
    @State private var deleting: Profile?
    @State private var tabs: [Session] = []
    @State private var serialOpen = false
    @State private var broadcastOpen = false
    @State private var syncSetup = false
    @State private var active: UUID?
    var hosts: [Profile] { book.state.hosts }
    var visible: [Profile] {
        hosts.filter { h in query.isEmpty || [h.title,h.address,h.group,h.login].joined(separator:" ").localizedCaseInsensitiveContains(query) }
            .sorted { a,b in a.favorite != b.favorite ? a.favorite : a.title.localizedStandardCompare(b.title) == .orderedAscending }
    }
    func upsert(_ h: Profile) { book.edit(h) }
    func launch(_ h: Profile?, sftp: Bool = false) {
        guard h?.valid != false else { return }
        add(Session(h,sftp:sftp))
    }
    func startTunnels(_ h: Profile) {
        guard h.valid, (h.tunnels ?? []).contains(where:\.valid) else { return }
        add(Session(tunnels:h))
    }
    func browse(_ h: Profile) {
        guard h.valid else { return }
        add(Session(browse:h))
    }
    func add(_ t: Session) {
        var number = 1
        while tabs.contains(where: { $0.tabName == t.tabName }) {
            number += 1
            t.tabName = t.title + " (" + String(number) + ")"
        }
        tabs.append(t)
        active = t.id
    }
    func duplicate(_ t: Session) {
        guard !t.isSerial else { return }
        if let job = t.transfer { files = job; return }
        if let b = t.browser { browse(b.host); return }
        if let r = t.tunnel { startTunnels(hosts.first { $0.id == r.host.id } ?? r.host); return }
        launch(t.credential?.host, sftp:t.credential != nil && !t.isSSH)
    }
    /// Connects an ended session again in its own tab. Terminals keep their scrollback.
    func reconnect(_ t: Session) {
        guard !t.view.running, let index = tabs.firstIndex(where: { $0.id == t.id }) else { return }
        if let restart = t.restart {
            restart()
            active = t.id
            t.view.window?.makeFirstResponder(t.view)
            return
        }
        let fresh: Session
        if let b = t.browser {
            fresh = Session(browse:b.host)
        } else if let r = t.tunnel {
            let host = hosts.first { $0.id == r.host.id } ?? r.host
            guard host.valid, (host.tunnels ?? []).contains(where:\.valid) else { NSSound.beep(); return }
            fresh = Session(tunnels:host)
        } else { return }
        fresh.tabName = t.tabName
        t.browser?.shutdown()
        t.chat.cancel()
        tabs[index] = fresh
        active = fresh.id
    }
    func fill(_ t: Session, _ source: PasswordSource) {
        if PasswordGate.enabled {
            // Touch ID replaces the confirmation dialog; the person still presses Return.
            Task { @MainActor in
                guard source.secret.exists else { noSavedPassword(source); return }
                guard await PasswordGate.shared.authorize("fill " + source.name + " into the terminal"),
                      active == t.id else { return }
                guard let data = try? source.secret.read() else { noSavedPassword(source); return }
                t.view.send(source:t.view,data:ArraySlice(data))
                t.view.window?.makeFirstResponder(t.view)
            }
            return
        }
        let prompt = NSAlert()
        prompt.messageText = "Fill the password prompt?"
        prompt.informativeText = source.detail + "\nOnly fill a verified password prompt. A shell or other program could display or log the password. Press Return yourself."
        prompt.addButton(withTitle:"Fill password")
        prompt.addButton(withTitle:"Cancel")
        guard prompt.runModal() == .alertFirstButtonReturn, active == t.id else { return }
        do {
            let data = try source.secret.read()
            t.view.send(source:t.view,data:ArraySlice(data))
            t.view.window?.makeFirstResponder(t.view)
        } catch { noSavedPassword(source) }
    }
    func noSavedPassword(_ source: PasswordSource) {
        let alert = NSAlert()
        alert.messageText = "No accessible password"
        alert.informativeText = source.missing
        alert.runModal()
    }
    /// Closes remote tabs with no typing and no output for the chosen time.
    func closeIdleSessions() {
        guard let limit = IdlePolicy.limit(minutes:idleMinutes) else { return }
        for t in tabs where t.closesWhenIdle && t.view.running && clock.timeIntervalSince(t.view.lastActivity) >= limit {
            close(t)
        }
    }
    @ViewBuilder func idleBanner(_ t: Session) -> some View {
        if t.closesWhenIdle, t.view.running,
           let left = IdlePolicy.remaining(idle:clock.timeIntervalSince(t.view.lastActivity),minutes:idleMinutes),
           left <= IdlePolicy.warning {
            HStack(spacing:10) {
                Image(systemName:"timer").foregroundColor(palette.warning)
                Text("No activity · closing in " + String(max(0,Int(left.rounded(.up)))) + " s").foregroundColor(palette.text)
                Button("Keep open") {
                    t.view.markActive()
                    clock = Date()
                    t.view.window?.makeFirstResponder(t.view)
                }.buttonStyle(PaletteButton(palette:palette))
            }
            .padding(.horizontal,12).padding(.vertical,8)
            .background(palette.panel,in:RoundedRectangle(cornerRadius:8))
            .overlay(RoundedRectangle(cornerRadius:8).stroke(palette.warning.opacity(0.5)))
            .padding(10)
        }
    }
    func close(_ t: Session) {
        t.browser?.shutdown()
        t.chat.cancel()
        t.view.terminate()
        tabs.removeAll { $0.id == t.id }
        if active == t.id { active = tabs.last?.id }
    }
    private var sidebar: some View {
        VStack(alignment:.leading,spacing:16) {
            (Text("#").foregroundColor(palette.accent) + Text("Jockey").foregroundColor(palette.text))
                .font(.title.bold()).accessibilityLabel("Jockey")
            Button { draft = Profile() } label: {
                Label("New host",systemImage:"plus").frame(maxWidth:.infinity)
            }.buttonStyle(PaletteButton(palette:palette)).keyboardShortcut("n")
            TextField("Search hosts or groups",text:$query).textFieldStyle(.roundedBorder)
            Text("HOSTS   \(visible.count)").font(.caption.bold()).foregroundColor(palette.secondary)
            ScrollView {
                LazyVStack(spacing:8) {
                    ForEach(HostSection.grouped(visible)) { group in section(group) }
                    if visible.isEmpty {
                        Text(hosts.isEmpty ? "Saved connections appear here." : "No matching hosts").foregroundColor(palette.secondary)
                    }
                }
            }
            Rectangle().fill(palette.text.opacity(0.08)).frame(height:1)
            VStack(alignment:.leading,spacing:2) {
                Menu {
                    if book.path.isEmpty {
                        Button("Enable folder sync…") { syncSetup = true }
                    } else {
                        Text(book.path)
                        if let checked = book.lastChecked {
                            Text("Last checked " + checked.formatted(date:.omitted,time:.shortened))
                        }
                        Button("Check now") { book.refresh() }
                        Button("Stop sync on this Mac") { book.stop() }.disabled(book.busy)
                    }
                } label: {
                    SidebarRowBody(palette:palette) {
                        Label(book.busy ? "Checking folder…" : book.status,
                              systemImage:book.failed ? "exclamationmark.icloud" : "icloud")
                    }
                }.menuStyle(.button).menuIndicator(.hidden).buttonStyle(.plain)
                Menu {
                    if let h = tabs.first(where:{ $0.id == active })?.credential?.host {
                        Button("Files on " + h.title) { browse(h) }
                        Divider()
                    }
                    ForEach(hosts.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }) { h in
                        Button(h.title + " · " + h.address) { browse(h) }
                    }
                } label: {
                    SidebarRowBody(palette:palette) { Label("Browse files…",systemImage:"folder") }
                }.menuStyle(.button).menuIndicator(.hidden).buttonStyle(.plain).disabled(hosts.isEmpty)
                    .help("Open a two-pane file browser: this Mac and the server")
                Button { broadcastOpen = true } label: {
                    Label("Send to SSH tabs…",systemImage:"paperplane")
                }.disabled(tabs.filter { $0.isSSH }.count < 2)
                Button { serialOpen = true } label: {
                    Label("Serial console…",systemImage:"cable.connector")
                }
                Button { launch(nil) } label: { Label("Local terminal",systemImage:"terminal") }.keyboardShortcut("t")
                Menu {
                    Picker("Color theme",selection:$palette) {
                        ForEach(WorkPalette.allCases,id:\.self) { theme in
                            Text(theme.rawValue).tag(theme)
                        }
                    }.pickerStyle(.inline).labelsHidden()
                } label: {
                    SidebarRowBody(palette:palette) { Label(palette.rawValue,systemImage:"paintpalette") }
                }.menuStyle(.button).menuIndicator(.hidden).buttonStyle(.plain).help("Color theme")
                Menu {
                    Picker("Close idle SSH tabs after",selection:$idleMinutes) {
                        ForEach(IdlePolicy.choices,id:\.self) { minutes in
                            Text(IdlePolicy.label(minutes)).tag(minutes)
                        }
                    }.pickerStyle(.inline)
                } label: {
                    SidebarRowBody(palette:palette) {
                        Label(idleMinutes == 0 ? "Idle close off" : "Idle close · " + String(idleMinutes) + " min",
                              systemImage:"timer")
                    }
                }.menuStyle(.button).menuIndicator(.hidden).buttonStyle(.plain)
                    .help("Close SSH, SFTP and SCP tabs after this long with no typing and no output")
            }.buttonStyle(SidebarRow(palette:palette))
            if let version = AppVersion.label {
                Button(version) { AppVersion.showAbout() }
                    .buttonStyle(.plain).font(.caption).foregroundColor(palette.secondary).help("About Jockey")
            }
        }.padding(18).background(palette.sidebar)
    }

    private var sessionArea: some View {
        VStack(spacing:0) {
            if let t = tabs.first(where: { $0.id == active }), let b = t.browser {
                tabBar
                FileBrowserView(browser:b,session:t,palette:palette,
                                reconnect:{ reconnect(t) },close:{ close(t) }).id(t.id)
                    .overlay(alignment:.top) { idleBanner(t) }
            } else if let t = tabs.first(where: { $0.id == active }), let r = t.tunnel {
                tabBar
                TunnelView(run:r,session:t,palette:palette,
                           reconnect:{ reconnect(t) },close:{ close(t) }).id(t.id)
            } else if let t = tabs.first(where: { $0.id == active }) {
                tabBar
                ConsoleActions(session:t,duplicate:{ duplicate(t) },
                               fill:{ fill(t,$0) },close:{ close(t) }).id(t.id.uuidString)
                Console(session:t).id(t.id)
                    // Overlay, not a row: resizing the terminal would make the shell redraw and reset the timer.
                    .overlay(alignment:.top) { idleBanner(t) }
                ChatDock(chat:t.chat) {
                    t.view.window?.makeFirstResponder(t.view)
                }.id(t.id.uuidString + "-chat")
            } else {
                Spacer()
                Image(systemName:"rectangle.connected.to.line.below").font(.system(size:48)).foregroundColor(palette.accent)
                Text(hosts.isEmpty ? "Your first connection" : "Open a session").font(.largeTitle.bold()).padding()
                Text(hosts.isEmpty ? "Save a host or start a shell on this Mac." : (sidebarVisible ? "Select a host in the sidebar to connect over SSH." : "Show the sidebar to choose a saved host.")).foregroundColor(palette.secondary)
                HStack {
                    if !sidebarVisible { Button("Show Sidebar") { sidebarVisible = true } }
                    Button("Add host") { draft = Profile() }.buttonStyle(PaletteButton(palette:palette))
                    Button("Open local shell") { launch(nil) }
                }.controlSize(.large).padding(24)
                Spacer()
            }
        }.frame(maxWidth:.infinity,maxHeight:.infinity)
    }

    var body: some View {
        GeometryReader { geo in
            let width = SidebarLayout.width(sidebarWidth,window:Double(geo.size.width))
            HStack(spacing:0) {
                sidebar
                    .frame(width:CGFloat(width))
                    .frame(width:sidebarVisible ? CGFloat(width) : 0,alignment:.leading)
                    .clipped()
                    .allowsHitTesting(sidebarVisible)
                    .accessibilityHidden(!sidebarVisible)
                    .opacity(sidebarVisible ? 1 : 0)
                if sidebarVisible {
                    SidebarDivider(width:$sidebarWidth,window:Double(geo.size.width),accent:palette.accent)
                }
                sessionArea
            }
        }.background(palette.base).frame(minWidth:830,minHeight:500)
        .toolbar {
            ToolbarItem(placement:.navigation) {
                Button {
                    sidebarVisible.toggle()
                    if !sidebarVisible, let tab = tabs.first(where:{ $0.id == active }) {
                        tab.view.window?.makeFirstResponder(tab.view)
                    }
                } label: {
                    Label(sidebarVisible ? "Hide Sidebar" : "Show Sidebar",systemImage:"sidebar.left")
                }
                .keyboardShortcut("s",modifiers:[.control,.command])
                .help(sidebarVisible ? "Hide Sidebar (⌃⌘S)" : "Show Sidebar (⌃⌘S)")
            }
        }
        .foregroundColor(palette.text).tint(palette.accent)
        .onChange(of:palette) { next in
            for tab in tabs { next.apply(to:tab.view) }
        }
        .task {
            while !Task.isCancelled {
                book.refresh()
                do { try await Task.sleep(nanoseconds: 20_000_000_000) } catch { break }
            }
        }
        .task {
            while !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: 5_000_000_000) } catch { break }
                clock = Date()
                closeIdleSessions()
            }
        }
        .sheet(item:$files) { job in
            TransferPanel(job:job,hosts:hosts) { task, args in
                if let args { add(Session(transfer:task,arguments:args)) }
                else { launch(task.host,sftp:true) }
            }
        }
        .sheet(isPresented:$serialOpen) {
            SerialPicker { device, baud, helper in
                add(Session(device:device,baud:baud,helper:helper))
            }
        }
        .sheet(isPresented:$syncSetup) { SyncSetup(book:book) }
        .sheet(isPresented:$broadcastOpen) {
            Broadcast(tabs:tabs.filter { $0.isSSH })
        }
        .sheet(item:$draft) { h in Editor(host:h,groups:groups) { upsert($0); collapsed.remove($0.group) } }
        .alert("Delete saved host?",isPresented:Binding(get:{ deleting != nil },set:{ if !$0 { deleting = nil } }), presenting:deleting) { h in
            Button("Delete",role:.destructive) { book.edit(h, deleted:true) }
            Button("Cancel",role:.cancel) {}
        }
        .onDisappear { for t in tabs { t.browser?.shutdown(); t.chat.cancel(); t.view.terminate() }; tabs = []; active = nil }
    }
    func row(_ h: Profile) -> some View {
        HStack {
            Button { launch(h) } label: {
                HStack {
                    Image(systemName:h.favorite ? "star.fill" : "server.rack").foregroundColor(palette.accent)
                    VStack(alignment:.leading,spacing:4) {
                        Text(h.title).bold()
                        Text((h.login.isEmpty ? "" : h.login + "@") + h.address).font(.caption).foregroundColor(palette.secondary)

                    }.lineLimit(1)
                    Spacer()
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).help("Connect to " + h.address + " on port " + h.port)
            Menu {
                Button("Connect via SSH") { launch(h) }
                Button("Browse files") { browse(h) }
                Button("Start tunnels") { startTunnels(h) }.disabled(!(h.tunnels ?? []).contains(where:\.valid))
                Button("Transfer one file (SFTP / SCP)…") { files = FileTransfer(host:h) }
                Button("Open SFTP shell") { launch(h,sftp:true) }
                Menu("Move to group") {
                    Button("Ungrouped") { var copy = h; copy.group = ""; upsert(copy) }
                    ForEach(groups,id:\.self) { name in
                        Button(name) { var copy = h; copy.group = name; upsert(copy); collapsed.remove(name) }
                    }
                    Button("New group…") { draft = h }
                }
                Button("Edit") { draft = h }
                Button(h.favorite ? "Remove favorite" : "Favorite") { var copy = h; copy.favorite.toggle(); upsert(copy) }
                Divider()
                Button("Delete",role:.destructive) { deleting = h }
            } label: { Image(systemName:"ellipsis") }.menuStyle(.borderlessButton).fixedSize()
        }.padding(10).background(palette.panel,in:RoundedRectangle(cornerRadius:9))
    }
    var tabBar: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal,showsIndicators:false) {
                HStack {
                    ForEach(tabs) { t in
                        SessionTab(session:t,terminal:t.view,selected:active == t.id,select:{ active = t.id },
                                   reconnect:{ reconnect(t) },
                                   duplicate:{ duplicate(t) },close:{ close(t) }).id(t.id)
                    }
                }.padding(6)
            }.onChange(of:active) { id in if let id { proxy.scrollTo(id) } }
        }.frame(height:50)
    }
}

struct Editor: View {
    @AppStorage("appearance.palette") private var palette: WorkPalette = .blueGrey
    @Environment(\.dismiss) var dismiss
    @State var host: Profile
    let groups: [String]
    /// 0 host and credentials, 1 session handling, 2 tunnels.
    @State private var page = 0
    @State private var password = ""
    @State private var problem = ""
    let save: (Profile) -> Void
    var credential: Credential { Credential(host:host) }
    func commit() {
        if !host.key.isEmpty && (!FileManager.default.isReadableFile(atPath:host.key) || host.key.hasSuffix(".pub")) {
            problem = "Choose a readable private key or clear the key path."
            return
        }
        do {
            if !password.isEmpty { try credential.write(password) }
            password = ""
            host.group = host.group.trimmingCharacters(in:.whitespacesAndNewlines)
            save(host)
            dismiss()
        } catch { problem = "Keychain could not save this password." }
    }
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            Text("SSH connection").font(.title.bold())
            Picker("Settings",selection:$page) {
                Text("Host and credentials").tag(0)
                Text("Session handling").tag(1)
                Text("Tunnels").tag(2)
            }.pickerStyle(.segmented).labelsHidden()
            if page == 1 {
                TimingPanel(host:$host)
            } else if page == 2 {
                ScrollView { TunnelEditor(host:$host) }.frame(maxHeight:420)
            } else {
                Form {
                    TextField("Display name",text:$host.label)
                    TextField("Host or IP",text:$host.address)
                    TextField("Port",text:$host.port)
                    TextField("Username",text:$host.login,prompt:Text("SSH default"))
                    HStack {
                        TextField("Group",text:$host.group,prompt:Text("New or existing group"))
                        Menu("Choose") {
                            Button("Ungrouped") { host.group = "" }
                            ForEach(groups,id:\.self) { name in Button(name) { host.group = name } }
                        }.fixedSize()
                    }
                    Toggle("Favorite",isOn:$host.favorite)
                    Divider()
                    Label("Private on this Mac",systemImage:"lock.fill").foregroundColor(palette.accent)
                    HStack {
                        TextField("SSH private key",text:$host.key,prompt:Text("SSH default"))
                        Button("Choose…") {
                            let panel = NSOpenPanel()
                            panel.showsHiddenFiles = true
                            panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ssh")
                            panel.message = "Choose a private key, such as id_ed25519. The public .pub file cannot sign in on its own."
                            if panel.runModal() == .OK, let url = panel.url { host.key = url.path }
                        }
                        if !host.key.isEmpty { Button("Clear") { host.key = "" } }
                    }
                    SecureField("Password",text:$password,prompt:Text("Leave blank to keep existing"))
                    Button("Forget saved password",role:.destructive) {
                        do { try credential.remove(); password = ""; problem = "Password cleared for this destination." }
                        catch { problem = "Could not remove password." }
                    }.disabled(!host.valid || host.login.isEmpty)
                }
            }
            Divider()
            if !problem.isEmpty { Text(problem).foregroundColor(palette.warning) }
            if page == 0 { Text("Passwords stay in your Keychain. Only host details are shared when linked. Enter a username to save a password. Jockey types it once at this host's SSH password prompt.").font(.callout).foregroundColor(palette.secondary).fixedSize(horizontal:false,vertical:true) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save host") { commit() }.keyboardShortcut(.defaultAction).disabled(!host.valid || (host.tunnels ?? []).contains { !$0.valid } || (!password.isEmpty && host.login.isEmpty) || password.utf8.contains(where: { $0 < 32 || $0 == 127 }))
            }
        }.padding(20).frame(width:500).paletteSheet(palette)
    }
}
