import SwiftUI

struct SerialPicker: View {
    @AppStorage("appearance.palette") private var palette: WorkPalette = .blueGrey
    @Environment(\.dismiss) var dismiss
    @State private var ports: [String] = []
    @State private var device = ""
    @State private var baud = 9600
    @State private var problem = ""
    let openPort: (String,Int,String) -> Void

    func scan() {
        problem = ""
        let names = (try? FileManager.default.contentsOfDirectory(atPath:"/dev")) ?? []
        ports = names.filter { $0.hasPrefix("cu.") }.sorted().map { "/dev/" + $0 }
        if !ports.contains(device) { device = "" }
    }
    func connect() {
        guard let helper = Bundle.main.url(forAuxiliaryExecutable:"JockeySerial"),
              FileManager.default.isExecutableFile(atPath:helper.path) else {
            problem = "Rebuild with Build.command to include the serial helper."
            return
        }
        guard ports.contains(device), FileManager.default.fileExists(atPath:device) else {
            problem = "Port unavailable. Refresh the list."
            return
        }
        openPort(device,baud,helper.path)
        dismiss()
    }
    var body: some View {
        VStack(alignment:.leading,spacing:16) {
            Text("Serial console").font(.title2.bold())
            HStack {
                Picker("Port",selection:$device) {
                    Text("Select a device").tag("")
                    ForEach(ports,id:\.self) { Text($0).tag($0) }
                }
                Button("Refresh") { scan() }
            }
            Picker("Baud rate",selection:$baud) {
                ForEach([1200,2400,4800,9600,19200,38400,57600,115200],id:\.self) {
                    Text(String($0)).tag($0)
                }
            }
            Text("8 data bits · No parity · 1 stop bit · No flow control").foregroundColor(palette.secondary)
            if ports.isEmpty { Text("Connect a serial adapter and refresh.") }
            if !problem.isEmpty { Text(problem).foregroundColor(palette.warning) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Connect") { connect() }.disabled(device.isEmpty).buttonStyle(PaletteButton(palette:palette))
            }
        }.padding(24).frame(width:480).paletteSheet(palette).onAppear { scan() }
    }
}

enum CommandLineCheck {
    static func valid(_ text: String) -> Bool {
        !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty &&
        text.utf8.count <= 1024 &&
        text.rangeOfCharacter(from:CharacterSet.controlCharacters.union(.newlines)) == nil
    }
}

@MainActor
struct Broadcast: View {
    @AppStorage("appearance.palette") private var palette: WorkPalette = .blueGrey
    @Environment(\.dismiss) var dismiss
    let tabs: [Session]
    @State private var selected = Set<UUID>()
    @State private var command = ""
    @State private var reviewing = false
    @State private var execute = false
    var targets: [Session] { tabs.filter { $0.isSSH && $0.view.running && selected.contains($0.id) } }
    func destination(_ tab: Session) -> String {
        guard let c = tab.credential else { return "" }
        let h = c.host
        let login = h.login.isEmpty ? "" : h.login + "@"
        return login + h.address + " · port " + h.port
    }
    func send() {
        guard reviewing, targets.count >= 2, CommandLineCheck.valid(command) else { return }
        let bytes = Array((command + (execute ? "\r" : "")).utf8)
        for tab in targets { tab.view.send(source:tab.view,data:bytes[...]) }
        dismiss()
    }
    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            Text(reviewing ? "Review SSH targets" : "Send to SSH tabs").font(.title2.bold())
            Text("Check that every selected tab is at an empty shell prompt. Input goes to the foreground program, even if it is asking for a password.").foregroundColor(palette.secondary).fixedSize(horizontal:false,vertical:true)
            ScrollView {
                VStack(alignment:.leading,spacing:10) {
                    ForEach(tabs) { t in
                        if !reviewing || selected.contains(t.id) {
                            Toggle(isOn:Binding(get:{ selected.contains(t.id) },set:{ enabled in
                                if enabled { selected.insert(t.id) } else { selected.remove(t.id) }
                            })) {
                                VStack(alignment:.leading) {
                                    Text("#" + String((tabs.firstIndex { $0.id == t.id } ?? 0) + 1) + "  " + t.tabName).bold()
                                    Text(destination(t) + (t.view.running ? "" : " · disconnected")).font(.caption)
                                }
                            }.disabled(reviewing || !t.view.running)
                        }
                    }
                }.frame(maxWidth:.infinity,alignment:.leading)
            }.frame(height:170)
            if reviewing {
                ScrollView { Text(verbatim:command).font(.body.monospaced()).frame(maxWidth:.infinity,alignment:.leading) }.frame(height:80)
                Text(execute ? "Return will be sent to every target." : "No Return will be sent.").foregroundColor(palette.warning)
            } else {
                TextField("One command, for example uptime",text:$command).font(.body.monospaced())
                Toggle("Send Return to run the command",isOn:$execute)
                Text("Select at least two SSH tabs. One line, up to 1024 bytes.").font(.caption)
            }
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                if reviewing {
                    Button("Back") { reviewing = false }
                    Button((execute ? "Run on " : "Insert into ") + String(targets.count) + " tabs") { send() }.buttonStyle(PaletteButton(palette:palette))
                } else {
                    Button("Review") { reviewing = true }.disabled(targets.count < 2 || !CommandLineCheck.valid(command))
                }
            }
        }.padding(24).frame(width:550).paletteSheet(palette)
    }
}
