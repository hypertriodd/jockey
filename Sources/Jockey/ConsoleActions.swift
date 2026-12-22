import SwiftUI
import AppKit
import SwiftTerm
import UniformTypeIdentifiers

@MainActor
struct ConsoleActions: View {
    let session: Session
    let duplicate: () -> Void
    let fill: (PasswordSource) -> Void
    let close: () -> Void
    @ObservedObject private var passwords = PasswordLibrary.shared
    @ObservedObject private var library = ScriptLibrary.shared
    @State private var managePasswords = false
    @State private var manageScripts = false
    @State private var showHistory = false
    @State private var history = ""
    @State private var listener: Any?
    @State private var captureFailed = false

    func openHistory() {
        history = String(decoding:session.view.getTerminal().getBufferAsData(kind:.active,encoding:.utf8),as:UTF8.self)
        showHistory = true
    }
    @AppStorage("session.toolbar.order") private var stored = ""
    @State private var customize = false
    @State private var target: SessionAction?
    private var order: [SessionAction] { SessionAction.decode(stored) }
    private var visible: [SessionAction] {
        // Scripts are for shells: SSH, local and serial tabs, not SFTP or transfers.
        order.filter { $0 != .scripts || session.isSSH || session.credential == nil }
    }
    /// The host's own login password, when the host has a username.
    private var login: Credential? {
        session.credential.flatMap { $0.host.login.isEmpty ? nil : $0 }
    }
    @ViewBuilder private var passwordItems: some View {
        if let login {
            Button("Host login · " + login.host.login + "@" + login.host.address) { fill(PasswordSource(login)) }
            Divider()
        }
        ForEach(passwords.items) { item in Button(item.title) { fill(PasswordSource(item)) } }
        if !passwords.items.isEmpty { Divider() }
        Button("Manage passwords…") { managePasswords = true }
    }
    private func type(_ script: Script) {
        guard script.problem == nil, session.view.running else { NSSound.beep(); return }
        let view = session.view
        view.send(source:view,data:Array(script.input(bracketed:view.getTerminal().bracketedPasteMode).utf8)[...])
        view.window?.makeFirstResponder(view)
    }

    @ViewBuilder private func control(_ item: SessionAction) -> some View {
        switch item {
        case .copy:
            Button { edit("copy:") } label: { Label("Copy",systemImage:"doc.on.doc") }
                .help("Copy selection (⌘C)")
        case .paste:
            Button { edit("paste:") } label: { Label("Paste",systemImage:"doc.on.clipboard") }
                .help("Paste clipboard into this terminal (⌘V)")
        case .export:
            Menu {
                Button("Visible screen as PNG…") { export(image:true) }
                Button("Terminal text with scrollback…") { export(image:false) }
            } label: { Label("Export",systemImage:"square.and.arrow.up") }.fixedSize().help("Export")
        case .scrollback:
            Button { openHistory() } label: { Label("Scrollback",systemImage:"text.magnifyingglass") }
                .keyboardShortcut("f",modifiers:[.command,.shift])
                .help("Scrollback (⇧⌘F)")
        case .ask:
            HStack(spacing:4) {
                Button { session.chat.ask(selection:selected) } label: { Label("Ask AI",systemImage:"sparkles") }
                    .help("Analyze highlighted text or open chat")
                Menu {
                    Button("Open chat without selection") { session.chat.open() }
                    Button("Ask AI about selection…") { session.chat.ask(selection:selected) }
                    Button("Analyze visible console…") { snapshot() }
                } label: { Image(systemName:"chevron.down") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("AI chat options")
            }
        case .duplicate:
            Button(action:duplicate) { Label("Duplicate Session",systemImage:"plus.square.on.square") }
                .keyboardShortcut("d",modifiers:.command)
                .disabled(session.isSerial)
                .help(session.isSerial ? "A serial device can only be opened once." : "Open a new connection with these settings")
        case .fill:
            if let login {
                HStack(spacing:4) {
                    Button { fill(PasswordSource(login)) } label: { Label("Fill Password",systemImage:"key") }
                        .help("Fill this host's password at a verified password prompt")
                    Menu { passwordItems } label: { Image(systemName:"chevron.down") }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Choose another password")
                }
            } else {
                Menu { passwordItems } label: { Label("Fill Password",systemImage:"key") }
                    .fixedSize().help("Fill a saved password at a verified password prompt")
            }
        case .scripts:
            Menu {
                ForEach(library.scripts) { script in
                    Button(script.title + (script.run ? " ⏎" : "")) { type(script) }.disabled(script.problem != nil)
                }
                if !library.scripts.isEmpty { Divider() }
                Button("Manage scripts…") { manageScripts = true }
            } label: { Label("Scripts",systemImage:"scroll") }
                .fixedSize().help("Type a saved script into this terminal (⏎ runs immediately)")
        case .close:
            Button(action:close) { Label("Close Session",systemImage:"xmark.circle") }
                .keyboardShortcut("w",modifiers:[.command,.shift])
                .help("Close Session (⇧⌘W)")
        }
    }

    private var controls: some View {
        HStack(alignment:.center,spacing:12) {
            ForEach(visible) { item in
                control(item)
                    .padding(.vertical,4)
                    .background(target == item ? Color.accentColor.opacity(0.25) : .clear,in:RoundedRectangle(cornerRadius:5))
                    .draggable("jockey-toolbar:" + item.rawValue)
                    .dropDestination(for:String.self) { strings,_ in
                        guard let value = strings.first,
                              let source = visible.first(where:{ "jockey-toolbar:" + $0.rawValue == value }) else { return false }
                        stored = SessionAction.encode(SessionAction.moving(source,onto:item,in:order))
                        return true
                    } isTargeted: { over in
                        if over { target = item } else if target == item { target = nil }
                    }
            }
            Spacer(minLength:0)
            Button { customize = true } label: { Image(systemName:"slider.horizontal.3") }
                .help("Customize toolbar")
        }.buttonStyle(.plain).lineLimit(1)
    }

    var body: some View {
        ViewThatFits(in:.horizontal) {
            controls.labelStyle(.titleAndIcon)
            controls.labelStyle(.iconOnly)
        }
        .frame(maxWidth:.infinity,alignment:.leading)
        .padding(.horizontal,14).padding(.vertical,8)
        .sheet(isPresented:$customize) { ToolbarOrderEditor(stored:$stored) }
        .sheet(isPresented:$managePasswords) { PasswordManager(library:passwords) }
        .sheet(isPresented:$manageScripts) { ScriptManager(library:library) }
        .sheet(isPresented:$showHistory,onDismiss:{ history = "" }) {
            HistoryReader(text:history)
        }
        .alert("Unable to capture this console. Select log text instead.",isPresented:$captureFailed) { Button("OK") {} }
        .onAppear { installMenu() }
        .onDisappear {
            if let listener { NSEvent.removeMonitor(listener) }
            listener = nil
        }
        Divider()
    }

    private var selected: String {
        let value: String? = session.view.getSelection()
        return value ?? ""
    }

    private func installMenu() {
        guard listener == nil else { return }
        listener = NSEvent.addLocalMonitorForEvents(matching:[.rightMouseDown,.leftMouseDown]) { event in
            guard event.type == .rightMouseDown || event.modifierFlags.contains(.control) else { return event }
            let view = session.view
            guard let window = view.window, window == event.window, window.attachedSheet == nil,
                  view.visibleRect.contains(view.convert(event.locationInWindow,from:nil)) else { return event }
            let text = selected
            let menu = NSMenu()
            menu.autoenablesItems = false
            let ask = menu.addItem(withTitle:"Ask AI about selection…",action:nil,keyEquivalent:"")
            ask.isEnabled = !text.isEmpty
            let analyze = menu.addItem(withTitle:"Analyze visible console…",action:nil,keyEquivalent:"")
            menu.addItem(.separator())
            let copy = menu.addItem(withTitle:"Copy",action:nil,keyEquivalent:"")
            copy.isEnabled = !text.isEmpty
            let paste = menu.addItem(withTitle:"Paste",action:nil,keyEquivalent:"")
            let handler = MenuHandler { item in
                if item === ask { session.chat.ask(selection:text) }
                if item === analyze { snapshot() }
                if item === copy { edit("copy:") }
                if item === paste { edit("paste:") }
            }
            for item in [ask,analyze,copy,paste] {
                item.target = handler
                item.action = #selector(MenuHandler.invoke(_:))
            }
            withExtendedLifetime(handler) { NSMenu.popUpContextMenu(menu,with:event,for:view) }
            return nil
        }
    }

    private func snapshot() {
        do {
            let png = try capturePNG()
            guard NSImage(data:png) != nil else { throw CocoaError(.fileReadCorruptFile) }
            session.chat.open(AIReview(image:png))
        }
        catch { captureFailed = true }
    }

    private func capturePNG() throws -> Data {
        let view = session.view
        let rect = view.visibleRect
        guard !rect.isEmpty, let bitmap = view.bitmapImageRepForCachingDisplay(in:rect) else {
            throw CocoaError(.fileWriteUnknown)
        }
        view.cacheDisplay(in:rect,to:bitmap)
        guard let bytes = bitmap.representation(using:.png,properties:[:]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        return bytes
    }

    private func edit(_ action: String) {
        let view = session.view
        view.window?.makeFirstResponder(view)
        if !NSApp.sendAction(NSSelectorFromString(action),to:view,from:nil) {
            NSSound.beep()
        }
    }

    private func export(image: Bool) {
        let view = session.view
        do {
            let data: Data
            if image {
                data = try capturePNG()
            } else {
                data = view.getTerminal().getBufferAsData(kind:.active,encoding:.utf8)
            }
            let panel = NSSavePanel()
            panel.allowedContentTypes = image ? [.png] : [.plainText]
            panel.nameFieldStringValue = image ? "Jockey-screen.png" : "Jockey-terminal.txt"
            panel.message = image ? "Save the visible terminal. Check for sensitive content." : "Save the active terminal buffer, including retained history. It may contain sensitive text."
            guard panel.runModal() == .OK, let url = panel.url else { return }
            try data.write(to:url,options:.atomic)
        } catch {
            NSAlert(error:error).runModal()
        }
    }
}

@MainActor
private final class MenuHandler: NSObject {
    let run: (NSMenuItem) -> Void
    init(_ run: @escaping (NSMenuItem) -> Void) { self.run = run }
    @objc func invoke(_ sender: NSMenuItem) { run(sender) }
}
