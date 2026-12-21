import SwiftUI
import AppKit

struct FileTransfer: Identifiable {
    enum Method: String { case sftp = "SFTP", scp = "SCP" }
    let id = UUID()
    var host: Profile
    var method: Method = .sftp
    var upload = true
    var local = ""
    var remote = ""

    var remoteOK: Bool {
        guard remote.hasPrefix("/"), !remote.contains("//"),
              !remote.split(separator:"/").contains(".."),
              remote.rangeOfCharacter(from:.controlCharacters) == nil else { return false }
        if !upload && remote.hasSuffix("/") { return false }
        if method == .scp {
            return remote.range(of:#"^/[A-Za-z0-9_./+-]*\z"#,options:.regularExpression) != nil
        }
        return remote.rangeOfCharacter(from:CharacterSet(charactersIn:"*?[]{}\\")) == nil
    }
    var arguments: [String]? {
        guard host.valid, remoteOK, local.hasPrefix("/"), local != "/",
              local.rangeOfCharacter(from:.controlCharacters) == nil else { return nil }
        var args = host.arguments(sftp:true)
        let endpoint = args.removeLast() + ":" + remote
        args.insert(method == .sftp ? "-s" : "-O",at:0)
        return args + (upload ? [local,endpoint] : [endpoint,local])
    }
    var destination: String {
        (host.login.isEmpty ? "" : host.login + "@") + host.address + " · port " + host.port
    }
}

struct TransferPanel: View {
    @AppStorage("appearance.palette") private var palette: WorkPalette = .blueGrey
    @Environment(\.dismiss) var dismiss
    @State var job: FileTransfer
    let hosts: [Profile]
    let start: (FileTransfer,[String]?) -> Void
    @State private var reviewing = false
    @State private var issue = ""
    var choices: [Profile] {
        ([job.host] + hosts.filter { $0.id != job.host.id }).sorted { $0.title < $1.title }
    }
    func browse() {
        if job.upload {
            let panel = NSOpenPanel()
            panel.canChooseDirectories = false
            panel.allowsMultipleSelection = false
            if panel.runModal() == .OK, let url = panel.url { job.local = url.path }
        } else {
            let panel = NSSavePanel()
            let name = (job.remote as NSString).lastPathComponent
            panel.nameFieldStringValue = name.isEmpty ? "download" : name
            if panel.runModal() == .OK, let url = panel.url { job.local = url.path }
        }
    }
    func proceed() {
        guard let arguments = job.arguments else { return }
        var directory: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath:job.local,isDirectory:&directory)
        guard !directory.boolValue, !job.upload || (exists && FileManager.default.isReadableFile(atPath:job.local)) else {
            issue = "Select a local file, not a folder. Uploads require a readable file."
            return
        }
        issue = ""
        if reviewing {
            start(job,arguments)
            dismiss()
        } else { reviewing = true }
    }
    var body: some View {
        VStack(alignment:.leading,spacing:15) {
            Text(reviewing ? "Review transfer" : "SFTP / SCP").font(.title2.bold())
            if reviewing {
                Text(job.method.rawValue + " · " + job.destination).bold()
                Text(job.upload ? "From this Mac" : "From server").foregroundColor(palette.secondary)
                Text(verbatim:job.upload ? job.local : job.remote).textSelection(.enabled)
                Text(job.upload ? "To server" : "To this Mac").foregroundColor(palette.secondary)
                Text(verbatim:job.upload ? job.remote : job.local).textSelection(.enabled)
                Text("An existing file at the destination may be overwritten.").foregroundColor(palette.warning)
            } else {
                Picker("Host",selection:Binding(get:{ job.host.id },set:{ id in
                    if let h = choices.first(where:{ $0.id == id }) { job.host = h; job.remote = "" }
                })) {
                    ForEach(choices) { h in Text(h.title + " · " + h.address).tag(h.id) }
                }
                Text(job.destination).font(.caption).foregroundColor(palette.secondary)
                Picker("Protocol",selection:$job.method) {
                    Text("SFTP").tag(FileTransfer.Method.sftp)
                    Text("SCP (legacy)").tag(FileTransfer.Method.scp)
                }.pickerStyle(.segmented)
                Picker("Direction",selection:$job.upload) {
                    Text("Upload").tag(true)
                    Text("Download").tag(false)
                }.pickerStyle(.segmented).onChange(of:job.upload) { _ in job.local = ""; job.remote = ""; issue = "" }
                TextField("Remote absolute path",text:$job.remote,prompt:Text(job.upload ? "/tmp/" : "/tmp/example.txt"))
                HStack {
                    Text(job.local.isEmpty ? "No local file chosen" : job.local).lineLimit(2).truncationMode(.middle)
                    Spacer()
                    Button(job.upload ? "Choose file…" : "Save as…") { browse() }
                }
                Text(job.method == .scp ? "Use SCP only with trusted older servers. Use simple remote paths without spaces or shell characters." : "One file per transfer. Use an absolute remote path without wildcards. For uploads, end a folder path with /.")
                    .foregroundColor(palette.secondary).fixedSize(horizontal:false,vertical:true)
                Button("Open interactive SFTP shell") { start(job,nil); dismiss() }.disabled(!job.host.valid)
            }
            if !issue.isEmpty { Text(issue).foregroundColor(palette.warning) }
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                if reviewing { Button("Back") { reviewing = false } }
                Button(reviewing ? (job.upload ? "Upload file" : "Download file") : "Review") { proceed() }
                    .buttonStyle(PaletteButton(palette:palette)).disabled(job.arguments == nil)
            }
        }.padding(24).frame(width:540).paletteSheet(palette)
    }
}
