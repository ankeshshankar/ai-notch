import SwiftUI

// One of each: the button, the words that can be clicked, the ground of a row, the column that scrolls and the column of the
// item that is open. The pages, the street and the sheets take them from here and only say which kind and how large.

// MARK: Buttons

/// Whether the keyboard is on a button itself. `isFocused` also answers for the list around it, and a button can only be
/// reached with the keys while the system's keyboard navigation is on.
@MainActor private func hasKeys(_ isFocused: Bool) -> Bool { isFocused && NSApplication.shared.isFullKeyboardAccessEnabled }

/// A button. Its kind says how it looks, the ways to make one (`.page`, `.dk`, `.street`) how large it is.
struct DashButtonStyle: ButtonStyle {
    enum Kind {
        /// The one thing to do, cream by night and dark brown by day, and the others beside it.
        case main, quiet
        /// On a panel and in a sheet.
        case panel
        /// In the street: cream for what comes first, by day too; wood for the rest, slate on the walls, and words alone.
        case first, wood, slate, plain
    }
    var kind = Kind.quiet
    var height: CGFloat = 34, size: CGFloat = 13.5, weight: CGFloat = 600, pad: CGFloat = 14, radius: CGFloat = 10
    /// Takes the width it is given.
    var isWide = false
    /// Its shortcut, seen while Option is held.
    var key: String?
    /// Nil: as the window is.
    var isDay: Bool?
    func makeBody(configuration: Configuration) -> some View { Face(style: self, configuration: configuration) }

    private struct Face: View {
        let style: DashButtonStyle, configuration: Configuration
        @State private var over = false
        @Environment(\.isEnabled) private var enabled
        @Environment(\.isFocused) private var focused
        @Environment(\.colorScheme) private var scheme
        @Environment(\.colorSchemeContrast) private var contrast
        @Environment(\.streetOption) private var option

        var body: some View {
            let down = configuration.isPressed, shape = RoundedRectangle(cornerRadius: style.radius, style: .continuous)
            configuration.label.font(.page(style.size, style.weight)).foregroundStyle(ink).lineLimit(1).fixedSize(horizontal: !style.isWide, vertical: true)
                .padding(.horizontal, style.pad).frame(maxWidth: style.isWide ? .infinity : nil).frame(height: style.height)
                .background(ground(down), in: shape).overlay(shape.strokeBorder(line, lineWidth: 1))
                .overlay { if hasKeys(focused) { RoundedRectangle(cornerRadius: style.radius + 2, style: .continuous).strokeBorder(DK.ring, lineWidth: 2).padding(-3) } }
                .overlay(alignment: .topTrailing) { if let key = style.key, option { shortcut(key) } }
                .opacity(enabled ? 1 : 0.5)
                .scaleEffect(down && !Motion.reduce ? 0.965 : 1).animation(.dashPress, value: down).animation(.easeOut(duration: 0.12), value: over)
                .contentShape(shape).onHover { over = $0 && enabled }.focusEffectDisabled()
        }

        private var isDay: Bool { style.isDay ?? (scheme == .light) }
        private func rgb(_ c: Int) -> Color { Color(nsColor: DK.hex(c)) }
        private var ink: Color {
            switch style.kind {
            case .main: DK.onMain
            case .quiet: PageInk.strong
            case .panel: DK.ink1
            case .first: rgb(0x24170a)
            case .wood: rgb(0xf3ebe2)
            case .slate, .plain: isDay ? rgb(0x1a1c1f) : rgb(0xeceae6)
            }
        }
        private func ground(_ down: Bool) -> Color {
            switch style.kind {
            case .main: down ? DK.mainPressed : over ? DK.mainHover : DK.main
            case .quiet: .white.opacity(isDay ? (over ? 0.75 : 0.5) : over ? 0.13 : 0.07)
            case .panel: down ? DK.pressed : over ? DK.hover : DK.raised
            case .first: over ? rgb(0xffe7c2) : rgb(0xf4d9ae)
            case .wood: isDay ? (over ? rgb(0x3d342c) : rgb(0x2b241f)) : over ? rgb(0x3a2f27) : rgb(0x2a211b)
            case .slate: isDay ? .black.opacity(over ? 0.12 : 0.07) : .white.opacity(over ? 0.14 : 0.07)
            case .plain: over ? (isDay ? .black.opacity(0.07) : .white.opacity(0.09)) : .clear
            }
        }
        private var line: Color {
            if contrast == .increased, style.kind != .plain { return style.kind == .wood || !isDay ? .white.opacity(0.4) : .black.opacity(0.4) }
            return switch style.kind {
            case .main, .plain: .clear
            case .panel: DK.hair
            case .first: isDay ? rgb(0xc79a55).opacity(0.7) : .clear
            case .wood: .white.opacity(isDay ? 0.08 : 0.12)
            case .quiet: isDay ? .black.opacity(0.16) : .white.opacity(0.12)
            case .slate: isDay ? .black.opacity(0.14) : .white.opacity(0.12)
            }
        }
        private func shortcut(_ key: String) -> some View {
            let shape = RoundedRectangle(cornerRadius: 6, style: .continuous), cream = rgb(0xf4d9ae)
            return Text(key).font(StudioFont.system(10.5, 600)).tracking(1).foregroundStyle(cream).padding(.horizontal, 6).padding(.vertical, 3)
                .background { shape.fill(rgb(0x0e0b09)).overlay(shape.strokeBorder(cream.opacity(0.4), lineWidth: 1)) }
                .fixedSize().offset(x: 5, y: -9).allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}
extension ButtonStyle where Self == DashButtonStyle {
    /// On a page: 34 high under a headline (32 in a small window), 28 in a row.
    static func page(main: Bool = false, _ height: CGFloat) -> DashButtonStyle {
        DashButtonStyle(kind: main ? .main : .quiet, height: height, size: height > 32 ? 13.5 : 12.5, pad: height > 32 ? 14 : 11, radius: height < 30 ? 8 : 10)
    }
    /// On a panel and in a sheet.
    static func dk(main: Bool = false, height: CGFloat = 32, size: CGFloat = 13, fill: Bool = false) -> DashButtonStyle {
        DashButtonStyle(kind: main ? .main : .panel, height: height, size: size, weight: main ? 600 : 500, pad: height < 28 ? 10 : 14, radius: height < 28 ? 7 : DK.controlRadius, isWide: fill)
    }
    static var dk: DashButtonStyle { .dk() }
    static var dkMain: DashButtonStyle { .dk(main: true) }
    /// In the street.
    static func street(_ kind: DashButtonStyle.Kind, isBig: Bool, isSmall: Bool = false, isWide: Bool = false, isDay: Bool, key: String? = nil) -> DashButtonStyle {
        var made = page(isSmall ? 28 : isBig ? 34 : 32)
        (made.kind, made.isWide, made.isDay, made.key) = (kind, isWide, isDay, key)
        return made
    }
}

/// Words that can be clicked: nothing but the words, until the pointer or the keys are on them.
struct PageWordsStyle: ButtonStyle {
    var size: CGFloat = 12.5, weight: CGFloat = 550, height: CGFloat = 20, pad: CGFloat = 7
    var ink = PageInk.row
    /// On dark wood, by day too.
    var isOnWood = false
    func makeBody(configuration: Configuration) -> some View { Face(style: self, configuration: configuration) }
    private struct Face: View {
        let style: PageWordsStyle, configuration: Configuration
        @State private var over = false
        @Environment(\.isEnabled) private var enabled
        @Environment(\.isFocused) private var focused
        var body: some View {
            let shape = RoundedRectangle(cornerRadius: style.height < 26 ? 7 : 8, style: .continuous), down = configuration.isPressed
            configuration.label.font(.page(style.size, style.weight)).foregroundStyle(over && style.isOnWood ? .white : style.ink).lineLimit(1).fixedSize()
                .padding(.horizontal, style.pad).frame(height: style.height)
                .background(style.isOnWood ? Color.white.opacity(down ? 0.18 : over ? 0.12 : 0) : down ? DK.ink(0.14) : over ? PageInk.chip : .clear, in: shape)
                .overlay { if hasKeys(focused) { shape.strokeBorder(DK.ring, lineWidth: 2) } }
                .opacity(enabled ? 1 : 0.5).contentShape(shape).onHover { over = $0 && enabled }.focusEffectDisabled()
        }
    }
}
extension ButtonStyle where Self == PageWordsStyle {
    static func words(_ size: CGFloat, _ weight: CGFloat = 550, ink: Color = PageInk.row, height: CGFloat = 20, pad: CGFloat = 7, isOnWood: Bool = false) -> PageWordsStyle {
        PageWordsStyle(size: size, weight: weight, height: height, pad: pad, ink: ink, isOnWood: isOnWood)
    }
}

/// The small arrow after words that show more right here: down while it is hidden, up while it is shown. Words that can be
/// pressed and have no ground of their own always have it, so that they do not look like plain text.
///
/// A symbol is painted anew in every frame of any movement near it, 7 ms each time. So the symbol only keeps the place, and
/// a picture of it, made once, is shown in the colour of the words.
struct PageChevron: View {
    var isOpen = false
    var size: CGFloat = 9
    @Environment(\.displayScale) private var scale
    @Environment(\.dkPicture) private var isPicture
    var body: some View {
        let name = isOpen ? "chevron.up" : "chevron.down"
        Image(systemName: name).font(.system(size: size, weight: .semibold)).hidden()
            .overlay { if let made = PageSymbols.image(name, size, isPicture ? 2 : scale) { made.renderingMode(.template) } }
            .accessibilityHidden(true)
    }
}

/// Symbols as pictures, one for each name, size and scale.
@MainActor private enum PageSymbols {
    private struct Key: Hashable { var name: String, size: CGFloat, scale: CGFloat }
    private static var made: [Key: Image] = [:]
    static func image(_ name: String, _ size: CGFloat, _ scale: CGFloat) -> Image? {
        let key = Key(name: name, size: size, scale: scale)
        if let hit = made[key] { return hit }
        guard let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: size, weight: .semibold)) else { return nil }
        let wide = Int((symbol.size.width * scale).rounded(.up)), high = Int((symbol.size.height * scale).rounded(.up))
        guard let context = CGContext(data: nil, width: wide, height: high, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.scaleBy(x: scale, y: scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        symbol.draw(in: CGRect(origin: .zero, size: symbol.size))
        NSGraphicsContext.restoreGraphicsState()
        made[key] = context.makeImage().map { Image(decorative: $0, scale: scale) }
        return made[key]
    }
}

/// Words that open something, with the small arrow after them; or that go back, with it before them.
struct PageLink: View {
    enum Arrow { case after, before, none }
    let text: String, isBig: Bool
    /// In a line of words it is as high as they are.
    var isInline = false
    var arrow = Arrow.after
    var isOnWood = false
    let action: () -> Void
    init(_ text: String, isBig: Bool, isInline: Bool = false, arrow: Arrow = .after, isOnWood: Bool = false, action: @escaping () -> Void) {
        self.text = text; self.isBig = isBig; self.isInline = isInline; self.arrow = arrow; self.isOnWood = isOnWood; self.action = action
    }
    var body: some View {
        let shown = switch arrow { case .after: text + " \u{203A}"; case .before: "\u{2039} " + text; case .none: text }
        Button(shown, action: action)
            .buttonStyle(isOnWood ? .words(isBig ? 13 : 12, 600, ink: .white, height: isBig ? 24 : 20, pad: 8, isOnWood: true) : .words(isBig ? 13 : 12.5, height: isInline ? 20 : isBig ? 28 : 26, pad: 9))
            .padding(.leading, isOnWood ? -8 : -9).padding(.trailing, isOnWood ? -8 : 0).accessibilityLabel(text)
    }
}

// MARK: Rows

/// What lies under a row: a little under the one that is open, a little more under the pointer.
struct PageRowField: View {
    var isLit = false, isOver = false, isPressed = false
    /// The one the headline speaks of.
    var isLead = false
    /// The keyboard is on it.
    var hasRing = false
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        shape.fill(Color(nsColor: DK.inkNS(light: 1, dark: 1))).opacity(isPressed ? 0.11 : (isLit ? 0.07 : isLead && !isOver ? 0.036 : 0) + (isOver ? 0.05 : 0))
            .animation(.dashSnappy, value: isLit).animation(.dashSnappy, value: isOver)
            .overlay { if hasRing { shape.strokeBorder(DK.ring, lineWidth: 2) } }
    }
}
extension View {
    /// Only the ground fades. The row's words are a group of their own, so they are not drawn anew in every frame of it.
    func pageRow(_ field: PageRowField, out: CGFloat = 0) -> some View {
        contentShape(Rectangle()).transaction { $0.animation = nil }.geometryGroup().background { field.padding(.horizontal, -out) }
    }
}

/// A row that can be clicked.
struct PageRowStyle: ButtonStyle {
    var isLit = false
    /// Pointed at, here or in the picture. A page that keeps this itself says that the row need not watch the pointer.
    var isOver = false
    var watches = true
    var hasRing = false
    /// How far the ground stands out of the row at both sides.
    var out: CGFloat = 0
    func makeBody(configuration: Configuration) -> some View { Face(style: self, configuration: configuration) }
    private struct Face: View {
        let style: PageRowStyle, configuration: Configuration
        @State private var over = false
        @Environment(\.isEnabled) private var enabled
        @Environment(\.isFocused) private var focused
        var body: some View {
            configuration.label
                .pageRow(PageRowField(isLit: style.isLit, isOver: style.isOver || over && enabled, isPressed: configuration.isPressed, hasRing: hasKeys(focused) || style.hasRing), out: style.out)
                .onHover { if style.watches { over = $0 } }.focusEffectDisabled()
        }
    }
}

// MARK: Columns

/// Where a column goes out of sight: the ground comes over it.
struct PageFade: View {
    var height: CGFloat = 26
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    var body: some View {
        let ground = PageGround.color(isDay: scheme == .light, isStrong: contrast == .increased)
        LinearGradient(colors: [ground.opacity(0), ground], startPoint: .top, endPoint: .bottom).frame(height: height).allowsHitTesting(false).accessibilityHidden(true)
    }
    /// Whether a list has words under its lower edge. `end`: what is free under its last line hides nothing.
    nonisolated static func hasMore(at y: CGFloat, height: CGFloat, content: CGFloat, end: CGFloat = 0) -> Bool { y + height < content - max(2, end) }
}

/// A column that scrolls when it must, and fades at its foot while there is more. The fade lies over it: under a mask the
/// whole column would be drawn anew with every change in it.
struct PageScroll<Content: View>: View {
    var fade: CGFloat = 26
    /// What is free under the last line of `content`.
    var end: CGFloat = 0
    @ViewBuilder var content: Content
    @State private var hasMore = false
    var body: some View {
        ScrollView(.vertical) { content }
            .scrollBounceBehavior(.basedOnSize)
            .onScrollGeometryChange(for: Bool.self, of: { [end] in PageFade.hasMore(at: $0.contentOffset.y, height: $0.containerSize.height, content: $0.contentSize.height, end: end) }) { hasMore = $1 }
            .overlay(alignment: .bottom) { PageFade(height: fade).opacity(hasMore ? 1 : 0) }
    }
}

/// The item that is open, in a column of its own: its head stays, what is known of it scrolls, and what can be done with it
/// stays at the foot.
struct PageOpened<Head: View, Known: View, Foot: View>: View {
    var fade: CGFloat = 26
    @ViewBuilder var head: Head
    @ViewBuilder var known: Known
    @ViewBuilder var foot: Foot
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            head
            PageScroll(fade: fade) { known.frame(maxWidth: .infinity, alignment: .leading) }
            foot
        }
        .accessibilityElement(children: .contain)
    }
}
extension PageOpened where Foot == EmptyView {
    init(fade: CGFloat = 26, @ViewBuilder head: () -> Head, @ViewBuilder known: () -> Known) { self.init(fade: fade, head: head, known: known) { EmptyView() } }
}
