import SwiftUI
import AppKit

enum SidebarLayout {
    static func width(_ requested: Double, window: Double) -> Double {
        let maximum = max(224.0, min(440.0,window - 556.0))
        return min(maximum,max(224.0,requested))
    }
}

struct SidebarDivider: View {
    @Binding var width: Double
    let window: Double
    let accent: Color
    @State private var start: Double?
    @State private var hovering = false

    private func cursor(_ over: Bool) {
        guard over != hovering else { return }
        hovering = over
        if over { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
    }
    var body: some View {
        Rectangle().fill(hovering || start != nil ? accent : Color.secondary.opacity(0.35))
            .frame(width:hovering ? 2 : 1)
            .frame(width:6)
            .contentShape(Rectangle())
            .onHover { cursor($0) }
            .onDisappear { cursor(false) }
            .gesture(DragGesture(minimumDistance:2,coordinateSpace:.global)
                .onChanged { gesture in
                    let origin = start ?? SidebarLayout.width(width,window:window)
                    start = origin
                    width = SidebarLayout.width(origin + Double(gesture.translation.width),window:window)
                }
                .onEnded { _ in start = nil })
            .onTapGesture(count:2) { width = 270 }
            .help("Drag to resize the sidebar. Double-click to reset.")
            .accessibilityLabel("Sidebar width")
            .accessibilityAdjustableAction { direction in
                let change = direction == .increment ? 20.0 : -20.0
                width = SidebarLayout.width(SidebarLayout.width(width,window:window) + change,window:window)
            }
    }
}
