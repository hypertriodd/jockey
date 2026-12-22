import SwiftUI
import AppKit

/// One saved SSH port forward.
struct Tunnel: Codable, Equatable, Hashable, Identifiable {
    enum Kind: String, Codable, CaseIterable {
        case local, remote, dynamic
        var title: String {
            switch self {
            case .local: return "Local"
            case .remote: return "Remote"
            case .dynamic: return "SOCKS proxy"
            }
        }
    }
    var id = UUID()
    var kind: Kind = .local
    /// local and SOCKS: the port on this Mac; remote: the port on the server.
    var listenPort = ""
    /// local: where the server connects; remote: where this Mac connects.
    var targetHost = "localhost"
    var targetPort = ""

    static func port(_ text: String) -> Int? {
        guard let n = Int(text.trimmingCharacters(in:.whitespaces)), (1...65535).contains(n) else { return nil }
        return n
    }
    static func validHost(_ text: String) -> Bool {
        text.range(of:#"^[A-Za-z0-9_:][A-Za-z0-9_.:-]*\z"#,options:.regularExpression) != nil
    }

    /// Why this tunnel can't start, or nil when it can.
    var problem: String? {
        guard let listen = Self.port(listenPort) else { return "Enter a port from 1 to 65535." }
        if kind != .remote && listen < 1024 { return "Ports below 1024 on this Mac need administrator rights. Use 1024 or higher." }
        if kind == .dynamic { return nil }
        guard Self.port(targetPort) != nil else { return "Enter a destination port from 1 to 65535." }
        guard Self.validHost(targetHost) else { return "Enter a destination host name or IP address." }
        return nil
    }
    var valid: Bool { problem == nil }

    private var target: String {
        let host = targetHost.contains(":") ? "[" + targetHost + "]" : targetHost
        return host + ":" + targetPort.trimmingCharacters(in:.whitespaces)
    }
    private var listen: String { listenPort.trimmingCharacters(in:.whitespaces) }

    /// ssh options for this forward. Ports on this Mac listen on 127.0.0.1 only, so other
    /// machines on the network can't use them.
    var arguments: [String]? {
        guard valid else { return nil }
        switch kind {
        case .local: return ["-L","127.0.0.1:" + listen + ":" + target]
        case .remote: return ["-R",listen + ":" + target]
        case .dynamic: return ["-D","127.0.0.1:" + listen]
        }
    }

    /// What to type or click to use it.
    var address: String {
        switch kind {
        case .local, .dynamic: return "localhost:" + listen
        case .remote: return "localhost:" + listen + " on the server"
        }
    }
    var summary: String {
        switch kind {
        case .local: return "This Mac's port " + listen + " → " + target + " as seen from the server"
        case .remote: return "Server's port " + listen + " → " + target + " as seen from this Mac"
        case .dynamic: return "SOCKS5 proxy on this Mac's port " + listen + ", traffic leaves from the server"
        }
    }
}

/// Runs a host's tunnels in one `ssh -N` login shown in a terminal, so prompts, the saved
/// password with Touch ID, and forwarding errors work as in SSH tabs.
@MainActor
final class TunnelRun: ObservableObject {
    enum Link: Equatable { case connecting, ready, ended }
    let host: Profile
    let tunnels: [Tunnel]
    let socket = FileBrowser.socketPath()
    weak var terminal: SessionTerminal?
    @Published private(set) var link: Link = .connecting

    init(host: Profile) {
        self.host = host
        tunnels = (host.tunnels ?? []).filter(\.valid)
    }

    /// ExitOnForwardFailure makes ssh stop, with its message in the log, when a port is
    /// taken instead of staying connected with a missing tunnel.
    func loginArguments(keepalive: Bool) -> [String] {
        ["-M","-S",socket,"-o","ControlPersist=no","-N","-o","ExitOnForwardFailure=yes"]
            + FileBrowser.testSSHOptions
            + tunnels.flatMap { $0.arguments ?? [] }
            + host.arguments(sftp:false,keepalive:keepalive)
    }

    func watch() {
        Task { [weak self] in
            while let self, !Task.isCancelled {
                if self.terminal?.running != true { self.link = .ended; return }
                if self.link == .connecting, FileManager.default.fileExists(atPath:self.socket),
                   await FileBrowser.exitStatus("/usr/bin/ssh",["-S",self.socket,"-O","check"] + self.host.arguments(sftp:false)) == 0 {
                    self.link = .ready
                }
                try? await Task.sleep(nanoseconds:500_000_000)
            }
        }
    }
}

/// The tunnel tab.
@MainActor
struct TunnelView: View {
    @ObservedObject var run: TunnelRun
    let session: Session
    let palette: WorkPalette
    let reconnect: () -> Void
    let close: () -> Void

    var body: some View {
        VStack(alignment:.leading,spacing:0) {
            HStack(spacing:12) {
                Image(systemName:"point.3.connected.trianglepath.dotted").font(.title2).foregroundColor(palette.ink)
                    .frame(width:40,height:40).background(palette.accent,in:RoundedRectangle(cornerRadius:9))
                VStack(alignment:.leading,spacing:3) {
                    Text(run.host.title).font(.headline).lineLimit(1)
                    Text("SSH tunnels · " + (run.host.login.isEmpty ? "" : run.host.login + "@") + run.host.address + ":" + run.host.port)
                        .font(.caption).foregroundColor(palette.secondary).lineLimit(1)
                }.layoutPriority(-1)
                Spacer(minLength:8)
                switch run.link {
                case .connecting:
                    ProgressView().controlSize(.small)
                    Text("Signing in…").foregroundColor(palette.secondary)
                case .ready:
                    Circle().fill(Color.green).frame(width:8,height:8)
                    Text(run.tunnels.count == 1 ? "1 tunnel open" : String(run.tunnels.count) + " tunnels open").foregroundColor(palette.secondary)
                case .ended:
                    Circle().fill(palette.warning).frame(width:8,height:8)
                    Text("Closed").foregroundColor(palette.secondary)
                    Button("Start again",action:reconnect).buttonStyle(PaletteButton(palette:palette))
                }
                Button("Close",action:close)
            }.padding(.horizontal,16).padding(.vertical,10)
            Rectangle().fill(palette.text.opacity(0.08)).frame(height:1)
            ScrollView {
                VStack(spacing:8) {
                    ForEach(run.tunnels) { t in row(t) }
                }.padding(16)
            }.frame(maxHeight:.infinity)
            Text(run.link == .connecting ? "Answer any prompt below to sign in." : "Connection log")
                .font(.caption.bold()).foregroundColor(palette.secondary).padding(.horizontal,16)
            Console(session:session)
                .frame(height:180)
                .clipShape(RoundedRectangle(cornerRadius:8))
                .overlay(RoundedRectangle(cornerRadius:8).stroke(palette.text.opacity(0.1)))
                .padding(16)
        }.background(palette.base)
    }

    private func row(_ t: Tunnel) -> some View {
        HStack(spacing:12) {
            Image(systemName:t.kind == .local ? "arrow.right.circle" : t.kind == .remote ? "arrow.left.circle" : "network")
                .font(.title3).foregroundColor(palette.accent).frame(width:24)
            VStack(alignment:.leading,spacing:3) {
                HStack(spacing:6) {
                    Text(t.kind.title).bold()
                    Text(t.address).font(.body.monospaced()).textSelection(.enabled)
                }
                Text(t.summary).font(.callout).foregroundColor(palette.secondary).lineLimit(2)
            }
            Spacer(minLength:8)
            if t.kind != .remote {
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(t.kind == .dynamic ? "socks5h://127.0.0.1:" + t.listenPort : "localhost:" + t.listenPort,forType:.string)
                }.disabled(run.link != .ready)
            }
            if t.kind == .local {
                Button("Open in browser") {
                    if let url = URL(string:"http://localhost:" + t.listenPort) { NSWorkspace.shared.open(url) }
                }.disabled(run.link != .ready).help("Opens http://localhost:" + t.listenPort)
            }
        }
        .padding(12).background(palette.panel,in:RoundedRectangle(cornerRadius:9))
        .opacity(run.link == .ended ? 0.5 : 1)
    }
}

/// The Tunnels page of the host editor.
struct TunnelEditor: View {
    @Binding var host: Profile
    private var list: Binding<[Tunnel]> {
        Binding(get:{ host.tunnels ?? [] },set:{ host.tunnels = $0.isEmpty ? nil : $0 })
    }

    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            Text("Port forwards started together with Start tunnels in this host's menu.")
                .font(.callout).fixedSize(horizontal:false,vertical:true)
            if list.wrappedValue.isEmpty {
                Text("No tunnels yet.").foregroundColor(.secondary)
            }
            ForEach(list) { $t in
                VStack(alignment:.leading,spacing:8) {
                    HStack {
                        Picker("Type",selection:$t.kind) {
                            ForEach(Tunnel.Kind.allCases,id:\.self) { Text($0.title).tag($0) }
                        }.pickerStyle(.segmented).labelsHidden()
                        Button(role:.destructive) { list.wrappedValue.removeAll { $0.id == t.id } } label: {
                            Image(systemName:"trash")
                        }.buttonStyle(.borderless).help("Remove this tunnel")
                    }
                    HStack {
                        TextField(t.kind == .remote ? "Server port" : "Port on this Mac",text:$t.listenPort).frame(width:130)
                        if t.kind != .dynamic {
                            Image(systemName:"arrow.right")
                            TextField(t.kind == .local ? "Host, from the server" : "Host, from this Mac",text:$t.targetHost)
                            TextField("Port",text:$t.targetPort).frame(width:70)
                        }
                    }.textFieldStyle(.roundedBorder)
                    Text(t.problem ?? t.summary).font(.caption)
                        .foregroundColor(t.problem == nil ? .secondary : .orange)
                        .fixedSize(horizontal:false,vertical:true)
                }.padding(10).frame(maxWidth:.infinity,alignment:.leading)
                .background(Color.primary.opacity(0.05),in:RoundedRectangle(cornerRadius:8))
            }
            HStack {
                Button { list.wrappedValue.append(Tunnel()) } label: { Label("Add tunnel",systemImage:"plus") }
                Spacer()
            }
            Text("Example: Local 8080 → localhost 80 opens the server's web page at localhost:8080 on this Mac.")
                .font(.caption).foregroundColor(.secondary).fixedSize(horizontal:false,vertical:true)
        }.padding(.vertical,8)
    }
}
