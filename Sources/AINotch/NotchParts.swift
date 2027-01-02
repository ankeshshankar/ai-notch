import SwiftUI

// What the notch's VPN page and its prompts are made of: straight on the notch's surface, no card around it and none
// inside it.

/// The only line it draws: one device pixel, a full point under Increase Contrast.
struct PanelLine: View {
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View { Rectangle().fill(Palette.hairline).frame(height: contrast == .increased ? 1 : 0.5) }
}

/// The scrolling part: 8 pt wider than its words on both sides, so a row's fill is not cut at the edge.
struct PanelScroll<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View { ScrollView(.vertical) { content().padding(.horizontal, 8) }.padding(.horizontal, -8) }
}

/// The mark that folds a part open: one size, one weight, a fill under the pointer.
struct NotchChevron: View {
    var key: String
    var open: Bool
    var symbols = (open: "chevron.up", closed: "chevron.down")
    var help: String
    var spoken: String
    var tap: () -> Void

    var body: some View {
        NotchHover(key: "fold:\(key)") { over in
            Button(action: tap) {
                Image(systemName: open ? symbols.open : symbols.closed).font(Typo.body(.medium)).foregroundStyle(over ? Palette.ink : Palette.ink3)
                    .frame(width: 24, height: 24)
                    .background(over ? NotchInk().hover : .clear, in: .rect(cornerRadius: 6, style: .continuous))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain).help(help).ax(spoken)
        }
    }
}

/// A small, quiet button, its word red when it ends something.
struct PanelButton: View {
    var title: String
    var urgent = false
    var spoken: String?
    var action: () -> Void

    init(_ title: String, urgent: Bool = false, spoken: String? = nil, action: @escaping () -> Void) {
        (self.title, self.urgent, self.spoken, self.action) = (title, urgent, spoken, action)
    }

    var body: some View {
        Button(title, action: action).buttonStyle(NotchGlass(urgent: urgent)).controlSize(.small).accessibilityLabel(spoken ?? title)
    }
}

/// The button: flat like the page's own, white where it is the one to press. The system's would go grey in
/// the notch's window, which is never key.
struct NotchGlass: ButtonStyle {
    var prominent = false
    /// It ends something: the word is red, the button stays as quiet as the others.
    var urgent = false

    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration, prominent: prominent, urgent: urgent) }

    private struct Face: View {
        var configuration: Configuration
        var prominent: Bool
        var urgent: Bool
        @State private var key = UUID().uuidString
        @Environment(\.controlSize) private var size
        @Environment(\.isEnabled) private var enabled
        @Environment(\.colorSchemeContrast) private var contrast

        var body: some View {
            let small = size == .small || size == .mini, down = configuration.isPressed, ink = NotchInk(strong: contrast == .increased)
            let shape = RoundedRectangle(cornerRadius: small ? 6 : NotchSize.control, style: .continuous)
            NotchHover(key: key) { over in
                configuration.label
                    .font(.system(size: 12, weight: prominent ? .semibold : .medium)).lineLimit(1)
                    .foregroundStyle(prominent ? Palette.onSelected : urgent ? Palette.failed : Palette.ink)
                    .padding(.horizontal, small ? 10 : 12).frame(minHeight: small ? 24 : 28)
                    .background(prominent ? Color.white.opacity(down ? 0.78 : over ? 1 : 0.90) : down ? ink.pressed : over && enabled ? ink.hover : ink.raised, in: shape)
                    .overlay { if !prominent { shape.strokeBorder(ink.hair, lineWidth: ink.strong ? 1 : 0.5) } }
                    .opacity(enabled ? 1 : 0.5)
                    .scaleEffect(down ? Motion.pressed : 1).animation(Motion.press, value: down)
                    .contentShape(shape)
            }
        }
    }
}
