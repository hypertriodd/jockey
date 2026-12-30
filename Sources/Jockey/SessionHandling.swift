import SwiftUI

struct TimingPanel: View {
    @Binding var host: Profile

    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            Text("SSH, SFTP and SCP").font(.headline)
            Picker("Connection timeout",selection:$host.connectSeconds) {
                Text("SSH config").tag(Int?.none)
                ForEach([5,10,15,30,60,120],id:\.self) { n in
                    Text("\(n) seconds").tag(Optional(n))
                }
            }
            Picker("SSH keepalive",selection:$host.probeSeconds) {
                Text("SSH config").tag(Int?.none)
                Text("Off").tag(Optional(0))
                ForEach([10,15,30,60,120,300],id:\.self) { n in
                    Text("Every \(n) seconds").tag(Optional(n))
                }
            }
            if let interval = host.probeSeconds, interval > 0 {
                Stepper("Missed replies: \(host.missedProbes ?? 3)",value:Binding(
                    get:{ host.missedProbes ?? 3 },set:{ host.missedProbes = $0 }),in:1...20)
                Text("An unresponsive connection closes after roughly \(interval * (host.missedProbes ?? 3)) seconds.")
            }
            Text("Keepalives request a reply after a quiet period without typing into your console. Server sign-out rules may still apply. Changes take effect on new connections.")
                .font(.callout).fixedSize(horizontal:false,vertical:true)
            HStack {
                Button("Use 15s timeout · 30s keepalive") {
                    host.connectSeconds = 15
                    host.probeSeconds = 30
                    host.missedProbes = 3
                }
                Button("Use SSH config") {
                    host.connectSeconds = nil
                    host.probeSeconds = nil
                    host.missedProbes = nil
                }
            }
            Divider()
            Toggle("Allow legacy algorithms",isOn:Binding(
                get:{ host.legacyAlgorithms == true },set:{ host.legacyAlgorithms = $0 ? true : nil }))
            Text("For old routers and switches that fail with “no matching key exchange method found”, or the same message for a host key type or cipher. Allows weak SHA-1 and CBC algorithms for this host only. Leave it off unless the host needs it.")
                .font(.callout).fixedSize(horizontal:false,vertical:true)
        }.padding(.vertical,8)
    }
}

@MainActor
struct SessionTab: View {
    let session: Session
    @ObservedObject var terminal: SessionTerminal
    let selected: Bool
    let select: () -> Void
    let reconnect: () -> Void
    let duplicate: () -> Void
    let close: () -> Void
    @AppStorage("appearance.palette") private var palette: WorkPalette = .blueGrey

    var body: some View {
        HStack(spacing:7) {
            Button(session.tabName,action:select)
            Button(action:close) { Image(systemName:"xmark").font(.caption) }.help("Close session")
        }
        .buttonStyle(.plain).padding(9)
        .background(selected ? palette.accent.opacity(0.18) : Color.clear,in:RoundedRectangle(cornerRadius:7))
        .contextMenu {
            // Not for transfers: running one again would repeat the copy.
            if terminal.ended && session.transfer == nil {
                Button("Reconnect",action:reconnect)
            }
            Button("Duplicate Session",action:duplicate).disabled(session.isSerial)
            Button("Close session",action:close)
        }
    }
}
