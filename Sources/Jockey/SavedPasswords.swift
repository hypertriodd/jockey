import SwiftUI

/// A password with a name of your choice, usable in any terminal tab. Only the name and
/// ID are kept in preferences; the password itself is in the Keychain.
struct SavedPassword: Identifiable, Codable, Equatable {
    var id = UUID()
    var name = ""
    var title: String { name.trimmingCharacters(in:.whitespaces).isEmpty ? "Untitled password" : name }
    var secret: LocalSecret {
        LocalSecret(service:"local.jockey.passwords",account:id.uuidString,label:"Jockey · " + title)
    }
    static func valid(_ password: String) -> Bool {
        !password.isEmpty && !password.utf8.contains { $0 < 32 || $0 == 127 }
    }
}

/// What Fill Password types: a host's login password or a named one.
struct PasswordSource {
    let name: String
    let detail: String
    let missing: String
    let secret: LocalSecret

    init(_ credential: Credential) {
        let h = credential.host
        name = "the saved password for " + h.login + "@" + h.address
        detail = h.login + "@" + h.address + "  port " + h.port
        missing = "Edit this host to save a password or allow Keychain access."
        secret = credential.item
    }
    init(_ password: SavedPassword) {
        name = "the password “" + password.title + "”"
        detail = password.title
        missing = "Replace this password in Manage passwords or allow Keychain access."
        secret = password.secret
    }
}

@MainActor
final class PasswordLibrary: ObservableObject {
    static let shared = PasswordLibrary()
    nonisolated static let key = "passwords.names"
    private let store: UserDefaults
    @Published private(set) var items: [SavedPassword] {
        didSet { if let data = try? JSONEncoder().encode(items) { store.set(data,forKey:Self.key) } }
    }
    init(store: UserDefaults = .standard) {
        self.store = store
        items = store.data(forKey:Self.key).flatMap { try? JSONDecoder().decode([SavedPassword].self,from:$0) } ?? []
    }
    func add(name: String, password: String) throws {
        let item = SavedPassword(name:name.trimmingCharacters(in:.whitespaces))
        try item.secret.write(password)
        items.append(item)
    }
    func rename(_ id: UUID, to name: String) {
        guard let i = items.firstIndex(where:{ $0.id == id }), items[i].name != name else { return }
        items[i].name = name
    }
    func remove(_ item: SavedPassword) throws {
        try item.secret.remove()
        items.removeAll { $0.id == item.id }
    }
    /// Shows the current names in Keychain Access too.
    func updateLabels() { for item in items { item.secret.relabel() } }
}

struct PasswordManager: View {
    @AppStorage("appearance.palette") private var palette: WorkPalette = .blueGrey
    @AppStorage(PasswordGate.settingKey) private var touchID = true
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var library: PasswordLibrary
    @State private var name = ""
    @State private var password = ""
    @State private var replacing: UUID?
    @State private var replacement = ""
    @State private var deleting: SavedPassword?
    @State private var note = ""

    private var canAdd: Bool { !name.trimmingCharacters(in:.whitespaces).isEmpty && SavedPassword.valid(password) }
    private func add() {
        guard canAdd else { return }
        do {
            try library.add(name:name,password:password)
            name = ""; password = ""; note = "Password saved."
        } catch { note = "Keychain could not save this password." }
    }
    private func replace(_ item: SavedPassword) {
        guard SavedPassword.valid(replacement) else { return }
        do {
            try item.secret.write(replacement)
            replacement = ""; replacing = nil; note = "“" + item.title + "” replaced."
        } catch { note = "Keychain could not save this password." }
    }

    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            Text("Passwords").font(.title2.bold())
            ScrollView {
                VStack(spacing:8) {
                    if library.items.isEmpty {
                        Text("No named passwords yet.").foregroundColor(palette.secondary).padding(.top,20)
                    }
                    ForEach(library.items) { item in row(item) }
                }.frame(maxWidth:.infinity)
            }.frame(height:220)
            Divider()
            HStack {
                TextField("Name, for example sudo on web servers",text:$name)
                SecureField("Password",text:$password).frame(width:160).onSubmit(add)
                Button("Add",action:add).disabled(!canAdd)
            }.textFieldStyle(.roundedBorder)
            if !note.isEmpty { Text(note).foregroundColor(palette.warning) }
            Text("Click a name to rename it. Passwords stay in this Mac's Keychain and are never shown or synced. "
                 + (touchID ? "Touch ID is asked each time one is filled." : "Touch ID is off in Settings, so Jockey asks for a confirmation instead."))
                .font(.callout).foregroundColor(palette.secondary).fixedSize(horizontal:false,vertical:true)
            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }.padding(20).frame(width:560).paletteSheet(palette)
        .onDisappear { library.updateLabels() }
        .alert("Delete this password?",isPresented:Binding(get:{ deleting != nil },set:{ if !$0 { deleting = nil } }),presenting:deleting) { item in
            Button("Delete",role:.destructive) {
                do { try library.remove(item); note = "" } catch { note = "Keychain could not remove this password." }
            }
            Button("Cancel",role:.cancel) {}
        } message: { Text($0.title + " is removed from the Keychain.") }
    }

    private func row(_ item: SavedPassword) -> some View {
        VStack(spacing:8) {
            HStack {
                Image(systemName:"key").foregroundColor(palette.accent)
                TextField("Name",text:Binding(get:{ library.items.first { $0.id == item.id }?.name ?? item.name },
                                              set:{ library.rename(item.id,to:$0) }))
                Button(replacing == item.id ? "Cancel" : "Replace…") {
                    replacement = ""
                    replacing = replacing == item.id ? nil : item.id
                }
                Button { deleting = item } label: { Image(systemName:"trash") }.buttonStyle(.borderless).help("Delete this password")
            }
            if replacing == item.id {
                HStack {
                    SecureField("New password",text:$replacement).onSubmit { replace(item) }
                    Button("Save") { replace(item) }.disabled(!SavedPassword.valid(replacement))
                }
            }
        }.textFieldStyle(.roundedBorder)
        .padding(8).background(palette.text.opacity(0.05),in:RoundedRectangle(cornerRadius:8))
    }
}
