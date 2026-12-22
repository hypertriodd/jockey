import SwiftUI

enum SessionAction: String, CaseIterable, Identifiable {
    case copy = "Copy"
    case paste = "Paste"
    case export = "Export"
    case scrollback = "Scrollback"
    case ask = "Ask AI"
    case duplicate = "Duplicate Session"
    case fill = "Fill Password"
    case scripts = "Scripts"
    case close = "Close Session"

    var id: String { rawValue }
    static func decode(_ stored: String) -> [Self] {
        var result: [Self] = []
        for item in stored.split(separator:"|").compactMap({ Self(rawValue:String($0)) }) + allCases {
            if !result.contains(item) { result.append(item) }
        }
        return result
    }
    static func encode(_ items: [Self]) -> String {
        items.map(\.rawValue).joined(separator:"|")
    }
    static func moving(_ source: Self, onto target: Self, in items: [Self]) -> [Self] {
        guard let a = items.firstIndex(of:source), let b = items.firstIndex(of:target) else { return items }
        var result = items
        result.remove(at:a)
        result.insert(source,at:b)
        return result
    }
}

struct ToolbarOrderEditor: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("appearance.palette") private var palette: WorkPalette = .blueGrey
    @Binding var stored: String
    var order: [SessionAction] { SessionAction.decode(stored) }
    func move(_ item: SessionAction, _ delta: Int) {
        guard let i = order.firstIndex(of:item), order.indices.contains(i+delta) else { return }
        stored = SessionAction.encode(SessionAction.moving(item,onto:order[i+delta],in:order))
    }
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            Text("Customize toolbar").font(.title2.bold())
            Text("Drag rows or use the arrows. The order applies to all tabs on this Mac.")
                .foregroundColor(palette.secondary).fixedSize(horizontal:false,vertical:true)
            List {
                ForEach(order) { item in
                    HStack {
                        Image(systemName:"line.3.horizontal").foregroundColor(palette.secondary)
                        Text(item.rawValue)
                        Spacer()
                        Button { move(item,-1) } label: { Image(systemName:"chevron.up") }
                            .disabled(item == order.first).help("Move left")
                        Button { move(item,1) } label: { Image(systemName:"chevron.down") }
                            .disabled(item == order.last).help("Move right")
                    }.buttonStyle(.borderless).padding(.vertical,3)
                }.onMove { from, to in
                    var list = order
                    list.move(fromOffsets:from,toOffset:to)
                    stored = SessionAction.encode(list)
                }
            }.frame(height:300)
            HStack {
                Button("Restore defaults") { stored = "" }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }.padding(20).frame(width:410).paletteSheet(palette)
    }
}
