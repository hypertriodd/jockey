import SwiftUI
import AppKit

struct HistoryReader: View {
    let text: String
    @Environment(\.dismiss) var dismiss
    @AppStorage("appearance.palette") private var palette: WorkPalette = .blueGrey
    @State private var query = ""
    var body: some View {
        let rows = text.components(separatedBy:"\n")
        let ids = rows.indices.filter { query.isEmpty || rows[$0].localizedCaseInsensitiveContains(query) }
        VStack(spacing:12) {
            HStack {
                Text("Scrollback").font(.title2.bold())
                Text("Snapshot · \(ids.count) lines").foregroundColor(palette.secondary)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            TextField("Filter lines…",text:$query)
            ScrollViewReader { proxy in
                HStack {
                    Button("Top") { if let first = ids.first { proxy.scrollTo(first,anchor:.top) } }
                    Button("Bottom") { if let last = ids.last { proxy.scrollTo(last,anchor:.bottom) } }
                    Spacer()
                    Button("Copy results") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(ids.map { rows[$0] }.joined(separator:"\n"),forType:.string)
                    }.disabled(ids.isEmpty)
                }
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:2) {
                        if ids.isEmpty { Text("No matching lines") }
                        ForEach(ids,id:\.self) { n in
                            Text(verbatim:rows[n].isEmpty ? " " : rows[n]).font(.body.monospaced()).textSelection(.enabled).id(n)
                        }
                    }.padding(10)
                }.background(palette.base).onChange(of:query) { _ in
                    if let first = ids.first { proxy.scrollTo(first,anchor:.top) }
                }
            }
        }.padding(20).frame(width:700,height:480).paletteSheet(palette)
    }
}
