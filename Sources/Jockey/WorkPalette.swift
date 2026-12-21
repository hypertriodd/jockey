import SwiftUI
import AppKit
import SwiftTerm

enum WorkPalette: String, CaseIterable {
    case blueGrey = "Blue Grey"
    case sage = "Soft Sage"
    case stone = "Warm Stone"

    static var saved: Self {
        Self(rawValue:UserDefaults.standard.string(forKey:"appearance.palette") ?? "") ?? .blueGrey
    }

    // Terminal, text, sidebar, panel, secondary, accent, button text, warning.
    var colors: [Int] {
        switch self {
        case .blueGrey: return [0x222C38,0xDFE6ED,0x2C3846,0x344252,0xB9C8D6,0x9BBADA,0x182A3C,0xEBC59C]
        case .sage: return [0x22282D,0xE2E3DF,0x2B3238,0x343C42,0xB9C3C7,0x8CB8AD,0x172827,0xE6B98C]
        case .stone: return [0x2D2B2A,0xE6E0D7,0x363330,0x413E39,0xD0C6B9,0xCEB798,0x31271E,0xF2BA99]
        }
    }
    private func rgb(_ index: Int) -> NSColor {
        let hex = colors[index]
        return NSColor(srgbRed:CGFloat((hex >> 16) & 255)/255,
                       green:CGFloat((hex >> 8) & 255)/255,
                       blue:CGFloat(hex & 255)/255,alpha:1)
    }
    var base: SwiftUI.Color { SwiftUI.Color(nsColor:rgb(0)) }
    var text: SwiftUI.Color { SwiftUI.Color(nsColor:rgb(1)) }
    var sidebar: SwiftUI.Color { SwiftUI.Color(nsColor:rgb(2)) }
    var panel: SwiftUI.Color { SwiftUI.Color(nsColor:rgb(3)) }
    var secondary: SwiftUI.Color { SwiftUI.Color(nsColor:rgb(4)) }
    var accent: SwiftUI.Color { SwiftUI.Color(nsColor:rgb(5)) }
    var ink: SwiftUI.Color { SwiftUI.Color(nsColor:rgb(6)) }
    var warning: SwiftUI.Color { SwiftUI.Color(nsColor:rgb(7)) }

    @MainActor func apply(to view: SessionTerminal) {
        view.nativeBackgroundColor = rgb(0)
        view.nativeForegroundColor = rgb(1)
        view.needsDisplay = true
    }
}

struct PaletteButton: ButtonStyle {
    let palette: WorkPalette
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.fontWeight(.semibold)
            .foregroundColor(enabled ? palette.ink : palette.secondary)
            .padding(.horizontal,13).padding(.vertical,7)
            .background(enabled ? palette.accent : palette.base,in:RoundedRectangle(cornerRadius:7))
            .opacity(configuration.isPressed ? 0.84 : 1)
            .contentShape(Rectangle())
    }
}

/// Borderless full-width sidebar row: icon + title, subtle highlight on hover/press.
struct SidebarRow: ButtonStyle {
    let palette: WorkPalette
    func makeBody(configuration: Configuration) -> some View {
        SidebarRowBody(palette:palette,pressed:configuration.isPressed) { configuration.label }
    }
}

struct SidebarRowBody<Content: View>: View {
    let palette: WorkPalette
    var pressed = false
    @ViewBuilder let content: () -> Content
    @Environment(\.isEnabled) private var enabled
    @State private var hover = false
    var body: some View {
        content()
            .labelStyle(SidebarLabel(palette:palette,enabled:enabled))
            .frame(maxWidth:.infinity,alignment:.leading)
            .padding(.horizontal,8).padding(.vertical,6)
            .background(palette.text.opacity(pressed ? 0.12 : (hover && enabled ? 0.07 : 0)),
                        in:RoundedRectangle(cornerRadius:6))
            .contentShape(Rectangle())
            .onHover { hover = $0 }
    }
}

struct SidebarLabel: LabelStyle {
    let palette: WorkPalette
    let enabled: Bool
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing:10) {
            configuration.icon.frame(width:18).foregroundColor(enabled ? palette.accent : palette.secondary.opacity(0.5))
            configuration.title.foregroundColor(enabled ? palette.text : palette.secondary.opacity(0.5))
        }
    }
}

extension View {
    func paletteSheet(_ palette: WorkPalette) -> some View {
        self.background(palette.panel).foregroundColor(palette.text).tint(palette.accent)
            .preferredColorScheme(.dark)
    }
}
