import SwiftUI

/// A named script kept on this Mac and typed into a terminal on request.
struct Script: Identifiable, Codable, Equatable {
    var id = UUID()
    var name = ""
    var body = ""
    /// Press Return after typing it.
    var run = false

    var title: String { name.trimmingCharacters(in:.whitespaces).isEmpty ? "Untitled script" : name }
    static let limit = 32_768
    var problem: String? {
        if body.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty { return "Enter at least one command." }
        if body.utf8.count > Self.limit { return "Scripts can be up to 32 KB." }
        return nil
    }

    /// One line is typed as is, so `cd` and `export` affect the open shell. More lines
    /// become a single `bash -c '…'` command: typed separately, the lines after a sudo
    /// would be swallowed by its password prompt. It also keeps `exit` from ending the session.
    var command: String {
        let text = body.replacingOccurrences(of:"\r\n",with:"\n").replacingOccurrences(of:"\r",with:"\n")
            .trimmingCharacters(in:.whitespacesAndNewlines)
        guard text.contains("\n") else { return text }
        return "bash -c '" + text.replacingOccurrences(of:"'",with:"'\\''") + "'"
    }

    /// What is sent to the terminal. Without bracketed paste a tab would trigger completion.
    func input(bracketed: Bool) -> String {
        let text = bracketed ? command : command.replacingOccurrences(of:"\t",with:"    ")
        return SessionTerminal.pasteText(text,bracketed:bracketed) + (run ? "\r" : "")
    }
}

@MainActor
final class ScriptLibrary: ObservableObject {
    static let shared = ScriptLibrary()
    nonisolated static let key = "scripts.library"
    private let store: UserDefaults
    @Published var scripts: [Script] {
        didSet { if let data = try? JSONEncoder().encode(scripts) { store.set(data,forKey:Self.key) } }
    }
    init(store: UserDefaults = .standard) {
        self.store = store
        scripts = store.data(forKey:Self.key).flatMap { try? JSONDecoder().decode([Script].self,from:$0) } ?? []
    }
}

struct ScriptManager: View {
    @AppStorage("appearance.palette") private var palette: WorkPalette = .blueGrey
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var library: ScriptLibrary
    @State private var selected: UUID?
    @State private var deleting: Script?

    private func add() {
        let script = Script(name:"New script")
        library.scripts.append(script)
        selected = script.id
    }
    /// Looks the script up by ID, so a field still ending its edit cannot write to a deleted row.
    private func binding(_ script: Script) -> Binding<Script> {
        Binding(get:{ library.scripts.first { $0.id == script.id } ?? script },
                set:{ new in
                    if let i = library.scripts.firstIndex(where:{ $0.id == new.id }) { library.scripts[i] = new }
                })
    }

    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            Text("Scripts").font(.title2.bold())
            HStack(alignment:.top,spacing:14) {
                VStack(alignment:.leading,spacing:8) {
                    List(selection:$selected) {
                        ForEach(library.scripts) { Text($0.title).lineLimit(1).tag($0.id) }
                            .onMove { library.scripts.move(fromOffsets:$0,toOffset:$1) }
                    }
                    HStack {
                        Button(action:add) { Label("New",systemImage:"plus") }
                        Button { deleting = library.scripts.first { $0.id == selected } } label: { Image(systemName:"trash") }
                            .disabled(selected == nil).help("Delete this script")
                    }
                }.frame(width:190)
                if let script = library.scripts.first(where:{ $0.id == selected }) {
                    let edit = binding(script)
                    VStack(alignment:.leading,spacing:8) {
                        TextField("Name",text:edit.name).textFieldStyle(.roundedBorder)
                        TextEditor(text:edit.body).font(.body.monospaced())
                            .overlay(RoundedRectangle(cornerRadius:5).stroke(palette.text.opacity(0.15)))
                        Toggle("Press Return automatically",isOn:edit.run)
                        Text(script.problem ?? (script.run ? "Runs as soon as you choose it." : "Typed into the terminal; you press Return."))
                            .font(.callout).foregroundColor(script.problem == nil ? palette.secondary : palette.warning)
                    }.id(script.id)
                } else {
                    Text(library.scripts.isEmpty ? "Add a script, for example sudo apt update and sudo apt install -y nginx on two lines." : "Select a script to edit it.")
                        .foregroundColor(palette.secondary).frame(maxWidth:.infinity,maxHeight:.infinity)
                }
            }.frame(height:340)
            Text("Several lines run together with bash. Scripts are saved unencrypted on this Mac, so keep passwords out of them: when sudo asks, use Fill Password.")
                .font(.callout).foregroundColor(palette.secondary).fixedSize(horizontal:false,vertical:true)
            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }.padding(20).frame(width:720).paletteSheet(palette)
        .onAppear { selected = library.scripts.first?.id }
        .alert("Delete this script?",isPresented:Binding(get:{ deleting != nil },set:{ if !$0 { deleting = nil } }),presenting:deleting) { script in
            Button("Delete",role:.destructive) {
                library.scripts.removeAll { $0.id == script.id }
                selected = library.scripts.first?.id
            }
            Button("Cancel",role:.cancel) {}
        } message: { Text($0.title) }
    }
}
