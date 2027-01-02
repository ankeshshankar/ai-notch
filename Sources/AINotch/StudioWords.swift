import AppKit
import SwiftUI

// The words on the studio's board and counter: ordinary SwiftUI text, laid out once at its final size. StudioView moves
// it with the drawing under it; nothing in here animates its own size.

enum StudioFont {
    /// Weights between the named ones, as in the design ("650" is between semibold and bold).
    static func system(_ size: CGFloat, _ weight: CGFloat) -> Font { Font(ns(size, weight)) }
    static func ns(_ size: CGFloat, _ weight: CGFloat) -> NSFont { .systemFont(ofSize: size, weight: value(weight)) }
    /// The commands' letters: Menlo, as on the pictures the design was chosen from.
    static func mono(_ size: CGFloat) -> Font { .custom("Menlo-Regular", fixedSize: size) }

    private static func value(_ css: CGFloat) -> NSFont.Weight {
        let steps: [(CGFloat, NSFont.Weight)] = [(400, .regular), (500, .medium), (600, .semibold), (700, .bold)]
        guard let i = steps.firstIndex(where: { css <= $0.0 }), i > 0 else { return css <= 400 ? .regular : .bold }
        let a = steps[i - 1], b = steps[i], t = (css - a.0) / (b.0 - a.0)
        return NSFont.Weight(a.1.rawValue + (b.1.rawValue - a.1.rawValue) * t)
    }
}

enum StudioInk {
    static let name = Color.white
    /// Increase Contrast: the quieter words come nearer to white, and lines and edges are drawn stronger.
    static var isStrong: Bool { NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast || CommandLine.arguments.contains("--strong") }
    static var quiet: Color { isStrong ? Color(white: 0.9) : Color(red: 0xaa / 255, green: 0xb0 / 255, blue: 0xb5 / 255) }
    static var faint: Color { isStrong ? Color(white: 0.85) : Color(red: 0x7f / 255, green: 0x86 / 255, blue: 0x8c / 255) }
    static var plate: Color { isStrong ? .white : Color(red: 0xe9 / 255, green: 0xdf / 255, blue: 0xd2 / 255) }
    static var tag: Color { isStrong ? .white : Color(red: 0xc3 / 255, green: 0xc8 / 255, blue: 0xcc / 255) }
    static let notice = Color(red: 1, green: 0xd0 / 255, blue: 0x8a / 255), bad = Color(red: 1, green: 0x8a / 255, blue: 0x86 / 255)
    static let sheet = Color(red: 0x14 / 255, green: 0x18 / 255, blue: 0x1c / 255)
    static var edge: Color { .white.opacity(isStrong ? 0.6 : 0.12) }
    static let arrow = Color(red: 0xd5 / 255, green: 0xd9 / 255, blue: 0xdc / 255)
    static let key = Color(red: 0xf4 / 255, green: 0xd9 / 255, blue: 0xae / 255)
    static let keyOver = Color(red: 0xff / 255, green: 0xe7 / 255, blue: 0xc2 / 255)
    static let keyInk = Color(red: 0x24 / 255, green: 0x17 / 255, blue: 0x0a / 255)
    static let button = Color(red: 0x2a / 255, green: 0x21 / 255, blue: 0x1b / 255)
    static let buttonOver = Color(red: 0x3a / 255, green: 0x2f / 255, blue: 0x27 / 255)
    static let buttonInk = Color(red: 0xf3 / 255, green: 0xeb / 255, blue: 0xe2 / 255)
    static let chip = Color(red: 0x0e / 255, green: 0x0b / 255, blue: 0x09 / 255)
    static let amber = Color(red: 1, green: 0xc3 / 255, blue: 0x6b / 255)
    static var mark: Color { isStrong ? .white : Color(red: 0x6e / 255, green: 0x75 / 255, blue: 0x7b / 255) }
    static let text = Color(red: 0xe6 / 255, green: 0xe8 / 255, blue: 0xea / 255)
    static let removed = Color(red: 1, green: 0xb4 / 255, blue: 0xb2 / 255), removedBack = Color(red: 1, green: 0x5a / 255, blue: 0x5f / 255).opacity(0.12)
    static let added = Color(red: 0xa8 / 255, green: 0xeb / 255, blue: 0xc2 / 255), addedBack = Color(red: 0x3f / 255, green: 0xd0 / 255, blue: 0x7a / 255).opacity(0.11)
    static var icon: Color { isStrong ? .white : Color(red: 0xcf / 255, green: 0xd3 / 255, blue: 0xd6 / 255) }
    static let signAmber = NSColor(srgbRed: 1, green: 0xd0 / 255, blue: 0x8a / 255, alpha: 1)
    static let signRed = NSColor(srgbRed: 1, green: 0x9a / 255, blue: 0x96 / 255, alpha: 1)
    static let signCalm = NSColor(srgbRed: 0xc9 / 255, green: 0xcd / 255, blue: 0xd1 / 255, alpha: 1)
}

/// What the words can ask for.
struct StudioActions {
    var act: (StudioItem, StudioItem.Action) -> Void = { _, _ in }
    /// An option of the item's question.
    var pick: (StudioItem, String) -> Void = { _, _ in }
    /// The arrows: one back (-1) or on (1).
    var turn: (Int) -> Void = { _ in }
    var dashboard: () -> Void = {}
    /// A click on something in the room, on a notice, on a line of the menu.
    var go: (StudioSpot) -> Void = { _ in }
    /// The agents that have no place in the room.
    var crew: () -> Void = {}
    var notice: (String) -> Void = { _ in }
    var choose: (String) -> Void = { _ in }
    /// VoiceOver pressed the closed notch.
    var open: () -> Void = {}
}

/// Whether ⌥ is held: names and shortcuts show.
@MainActor
final class StudioKeys: ObservableObject {
    @Published var areShown = false
}

/// Hover inside the notch comes from the controller's pointer tick (SwiftUI's own never fires in a window that is never
/// key), in the points of the piece the button is on.
struct StudioHover<Content: View>: View {
    @Environment(\.hoverHub) private var hub
    var key: String
    @ViewBuilder var content: (Bool) -> Content
    var body: some View { if let hub { Zone(hub: hub, key: key, content: content) } else { content(false) } }

    private struct Zone: View {
        @ObservedObject var hub: HoverHub
        var key: String
        var content: (Bool) -> Content
        var body: some View {
            content(hub.hovered == key)
                // In a list that scrolls, only the part that is seen.
                .onGeometryChange(for: CGRect.self, of: { g in
                    let all = g.frame(in: .named(StudioPiece.space))
                    guard let window = g.bounds(of: .scrollView) else { return all }
                    let seen = window.intersection(CGRect(origin: .zero, size: g.size))
                    return seen.isNull ? .zero : seen.offsetBy(dx: all.minX, dy: all.minY)
                }) { hub.zones[key] = $0 }
                .onDisappear { hub.zones[key] = nil }
        }
    }
}

/// The lowest lines of a list fade while more follows below them, and stand clear at its end.
private struct FadesWhileMoreFollows: ViewModifier {
    @State private var follows = false

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: Bool.self) { $0.contentSize.height - $0.visibleRect.maxY > 2 } action: { _, now in follows = now }
            .mask {
                VStack(spacing: 0) {
                    Rectangle()
                    LinearGradient(colors: [.black, .black.opacity(follows ? 0.04 : 1)], startPoint: .top, endPoint: .bottom).frame(height: 34)
                }
            }
    }
}

/// The board: whose it is, what it wants, and the thing itself, still and sharp.
struct StudioBoardWords: View {
    var item: StudioItem
    /// "1 of 3" and which arrows go somewhere; nil for one item alone.
    var place: (index: Int, count: Int)?
    var actions = StudioActions()
    /// The most the words under the header take; what is longer scrolls.
    var cap: CGFloat = 264

    var body: some View {
        let title = title
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                Text(title.name).font(Self.nameFont).tracking(-0.17).foregroundStyle(StudioInk.name).lineLimit(1).fixedSize().help(title.name == item.name ? "" : item.name)
                Text(title.what).font(Self.whatFont).foregroundStyle(StudioInk.quiet).lineLimit(1).fixedSize().help(title.what == item.what ? "" : item.what)
                if !item.more.isEmpty { more }
                Spacer(minLength: 0)
                if let place { turner(place) }
            }
            .frame(height: 22)
            words
        }
        .padding(EdgeInsets(top: 14, leading: 20, bottom: 15, trailing: 18))
        .frame(width: StudioSize.boardWidth, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .overlay { if StudioInk.isStrong { RoundedRectangle(cornerRadius: 15).strokeBorder(.white.opacity(0.6), lineWidth: 1) } }
        .accessibilityElement(children: .contain).accessibilityLabel(item.name)
    }

    private static let nameFont = StudioFont.system(15, 640), whatFont = StudioFont.system(13.5, 400)
    private static let inner = StudioSize.boardWidth - 38
    /// The name and what it wants on one line, each ending at a whole word: a long name gives way first.
    private var title: (name: String, what: String) {
        let room = Self.inner - 7 - (item.more.isEmpty ? 0 : 27) - (place == nil ? 0 : 104), name = StudioFont.ns(15, 640), what = StudioFont.ns(13.5, 400)
        let most = room - min(110, WholeWords.width(item.name, name)), words = WholeWords.fit(item.what, width: most, font: what)
        return (WholeWords.fit(item.name, width: room - WholeWords.width(words, what), font: name), words)
    }

    private var more: some View {
        StudioHover(key: "studio:more") { over in
            StudioGlyph(kind: .info).foregroundStyle(over ? .white : StudioInk.faint).frame(width: 20, height: 20).contentShape(.rect).help(item.more.joined(separator: "\n"))
                .accessibilityElement().accessibilityLabel("More information").accessibilityValue(item.more.joined(separator: "\n"))
        }
    }

    @ViewBuilder private var words: some View {
        switch item.body {
        case .command(let text):
            let isLong = text.count > 60
            // Heights end in the middle of a line, so that a cut list never looks like a whole one.
            scroll(min(cap, isLong ? 161 : 143)) {
                Text(text).font(StudioFont.mono(isLong ? 13 : 19)).tracking(-0.2).foregroundStyle(StudioInk.name).lineHeight(.exact(points: isLong ? 19 : 26)).offset(y: 1)
                    .textSelection(.enabled)
            }
        case .say(let text): scroll(min(cap, 150)) { say(text) }
        case .change(let lines, let file):
            VStack(alignment: .leading, spacing: 8) {
                if !file.isEmpty { Text(Self.path(file)).font(.system(size: 12)).foregroundStyle(StudioInk.quiet).lineLimit(1).help(file) }
                scroll(min(cap - 23, 161)) {
                    VStack(alignment: .leading, spacing: 0) { ForEach(Array(lines.enumerated()), id: \.offset) { _, line in change(line) } }.clipShape(.rect(cornerRadius: 8))
                }
            }
        case .plan(let lines):
            scroll(min(cap, 220)) { VStack(alignment: .leading, spacing: 0) { ForEach(Array(lines.enumerated()), id: \.offset) { _, line in step(line) } } }
        case .ask(let question, let options, let isMany):
            let rows = VStack(spacing: 3) { ForEach(options) { option($0, isMany) } }.padding(.top, 9)
            // The question stays above its answers while they scroll. A very long one, or a very low screen, leaves
            // them no room: then both scroll.
            if question.count > 260 || cap < 160 {
                scroll(cap) { VStack(alignment: .leading, spacing: 0) { say(question).padding(.leading, 8).padding(.trailing, 6); rows } }
                    .padding(.leading, -8).padding(.trailing, -6)
            } else {
                CappedColumn(cap: cap) {
                    say(question)
                    scroll(.infinity) { rows }.padding(.leading, -8).padding(.trailing, -6).givesWay()
                }
            }
        }
    }

    private func scroll(_ most: CGFloat, @ViewBuilder _ content: () -> some View) -> some View {
        let list = ScrollView(.vertical, showsIndicators: false) { content().frame(maxWidth: .infinity, alignment: .leading) }.modifier(FadesWhileMoreFollows())
        // A list that gives way in a column takes the height it is given; CappedHeight would insist on its own.
        return Group { if most.isFinite { CappedHeight(cap: most) { list } } else { list } }
    }

    /// The one sentence, large; a long one a step smaller.
    private func say(_ text: String) -> some View {
        let isLong = text.count > 130
        return Text(text).font(StudioFont.system(isLong ? 15 : 19, 500)).tracking(isLong ? -0.1 : -0.2).foregroundStyle(StudioInk.name).lineHeight(.exact(points: isLong ? 21 : 25)).fixedSize(horizontal: false, vertical: true)
    }

    private func change(_ line: StudioItem.Line) -> some View {
        let sign = line.kind == .removed ? "\u{2212}" : line.kind == .added ? "+" : " "
        let ink = line.kind == .removed ? StudioInk.removed : line.kind == .added ? StudioInk.added : StudioInk.text
        return HStack(alignment: .top, spacing: 8) {
            Text(sign)
            Text(line.text.isEmpty ? " " : line.text).frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(StudioFont.mono(12.5)).foregroundStyle(ink).lineHeight(.exact(points: 19)).padding(.horizontal, 10)
        .background(line.kind == .removed ? StudioInk.removedBack : line.kind == .added ? StudioInk.addedBack : Color.clear)
        .accessibilityElement(children: .ignore).accessibilityLabel((line.kind == .removed ? "Removed: " : line.kind == .added ? "Added: " : "") + line.text)
    }

    /// A line of a plan as it was written: its number or dash stands before it, a heading is stronger.
    private func step(_ text: String) -> some View {
        let line = Self.planLine(text)
        return HStack(alignment: .top, spacing: 7) {
            if let mark = line.mark { Text(mark).foregroundStyle(StudioInk.quiet).monospacedDigit().frame(minWidth: 16, alignment: .trailing) }
            Text(line.text).fontWeight(line.isHeading ? .semibold : .regular).fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(size: 14)).foregroundStyle(StudioInk.text).lineHeight(.exact(points: 22)).padding(.leading, line.indent)
    }
    static func planLine(_ text: String) -> (mark: String?, text: String, isHeading: Bool, indent: CGFloat) {
        let spaces = text.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }, indent = CGFloat(min(3, spaces / 2)) * 12
        var words = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "")
        if words.hasPrefix("#") { return (nil, words.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces), true, indent) }
        for dash in ["- ", "* ", "\u{2022} "] where words.hasPrefix(dash) { words.removeFirst(dash.count); return ("\u{2022}", words, false, indent) }
        let digits = words.prefix(while: \.isNumber), rest = words.dropFirst(digits.count)
        if !digits.isEmpty, digits.count < 3, rest.hasPrefix(". ") || rest.hasPrefix(") ") { return ("\(digits).", String(rest.dropFirst(2)), false, indent) }
        return (nil, words, false, indent)
    }

    /// Where the file is, from its own name backwards: whole folders, as many as there is room for.
    static func path(_ file: String) -> String {
        let font = NSFont.systemFont(ofSize: 12)
        var parts = file.split(separator: "/", omittingEmptySubsequences: false).map(String.init), text = file
        while WholeWords.width(text, font) > inner, parts.count > 1 { parts.removeFirst(); text = "\u{2026}/" + parts.joined(separator: "/") }
        return text
    }

    private func option(_ option: StudioItem.Option, _ isMany: Bool) -> some View {
        StudioHover(key: "studio:option:\(option.title)") { over in
            Button { actions.pick(item, option.title) } label: {
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: isMany ? 5 : 9, style: .circular).fill(option.isPicked ? StudioInk.amber : .clear)
                        if !option.isPicked { RoundedRectangle(cornerRadius: isMany ? 5 : 9, style: .circular).strokeBorder(over ? StudioInk.amber : StudioInk.mark, lineWidth: 1.5) }
                        if option.isPicked { StudioGlyph(kind: .check).foregroundStyle(StudioInk.keyInk) }
                    }
                    .frame(width: 18, height: 18)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(option.title).font(StudioFont.system(14.5, 600)).foregroundStyle(StudioInk.name).fixedSize(horizontal: false, vertical: true)
                        if let detail = option.detail {
                            Text(WholeWords.lines(detail, 2, width: Self.inner - 38, font: .systemFont(ofSize: 12.5))).font(.system(size: 12.5)).foregroundStyle(StudioInk.quiet).lineHeight(.exact(points: 16)).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }
                .padding(EdgeInsets(top: 5, leading: 10, bottom: 6, trailing: 12)).frame(minHeight: 45)
                .background(Color.white.opacity(over ? 0.08 : 0), in: .rect(cornerRadius: 10)).contentShape(.rect)
            }
            .buttonStyle(.plain).help(option.detail ?? "")
            .accessibilityLabel(option.title).accessibilityValue(option.detail ?? "").accessibilityAddTraits(option.isPicked ? .isSelected : [])
        }
    }

    private func turner(_ place: (index: Int, count: Int)) -> some View {
        HStack(spacing: 2) {
            arrow(.back, "Previous", -1, isOn: place.index > 0)
            Text("\(place.index + 1) of \(place.count)").font(.system(size: 12.5).monospacedDigit()).foregroundStyle(StudioInk.quiet)
            arrow(.on, "Next", 1, isOn: place.index + 1 < place.count)
        }
        .fixedSize()
    }

    private func arrow(_ kind: StudioGlyph.Kind, _ label: String, _ by: Int, isOn: Bool) -> some View {
        StudioHover(key: "studio:\(label)") { over in
            Button { actions.turn(by) } label: {
                StudioGlyph(kind: kind).foregroundStyle(StudioInk.arrow.opacity(isOn ? 1 : 0.35)).frame(width: 24, height: 24)
                    .background(Color.white.opacity(over && isOn ? 0.09 : 0), in: .rect(cornerRadius: 7)).contentShape(.rect)
            }
            .buttonStyle(.plain).disabled(!isOn).accessibilityLabel(label)
        }
    }
}

/// The design's small drawings, as it drew them.
struct StudioGlyph: View {
    enum Kind { case back, on, info, menu, dashboard, check }
    var kind: Kind

    var body: some View {
        switch kind {
        case .back: line(8, 12, 1.8) { $0.addLines([CGPoint(x: 6.5, y: 1.5), CGPoint(x: 2, y: 6), CGPoint(x: 6.5, y: 10.5)]) }
        case .on: line(8, 12, 1.8) { $0.addLines([CGPoint(x: 1.5, y: 1.5), CGPoint(x: 6, y: 6), CGPoint(x: 1.5, y: 10.5)]) }
        case .info:
            line(14, 14, 1.3, .butt) {
                $0.addEllipse(in: CGRect(x: 1, y: 1, width: 12, height: 12))
                $0.move(to: CGPoint(x: 7, y: 6.2)); $0.addLine(to: CGPoint(x: 7, y: 9.8))
                $0.move(to: CGPoint(x: 7, y: 3.9)); $0.addLine(to: CGPoint(x: 7, y: 4.5))
            }
        case .check: line(10, 8, 2) { $0.addLines([CGPoint(x: 1.2, y: 4.2), CGPoint(x: 3.8, y: 6.8), CGPoint(x: 8.8, y: 1.2)]) }
        case .menu: Path { p in for x in [2.0, 9, 16] { p.addEllipse(in: CGRect(x: x - 1.7, y: 0.3, width: 3.4, height: 3.4)) } }.fill().frame(width: 18, height: 4)
        case .dashboard:
            line(18, 16, 1.6, .butt) {
                $0.addRoundedRect(in: CGRect(x: 1, y: 1, width: 16, height: 14), cornerSize: CGSize(width: 3, height: 3))
                $0.addLines([CGPoint(x: 7, y: 1), CGPoint(x: 7, y: 15)])
                $0.addLines([CGPoint(x: 7, y: 7), CGPoint(x: 17, y: 7)])
            }
        }
    }
    private func line(_ w: CGFloat, _ h: CGFloat, _ thick: CGFloat, _ cap: CGLineCap = .round, _ draw: (inout Path) -> Void) -> some View {
        var path = Path()
        draw(&path)
        return path.stroke(style: StrokeStyle(lineWidth: thick, lineCap: cap, lineJoin: cap == .round ? .round : .miter)).frame(width: w, height: h)
    }
}

/// The counter's buttons: one click each, with the shortcut on them while ⌥ is held.
struct StudioCounterWords: View {
    var item: StudioItem
    @ObservedObject var keys: StudioKeys
    var actions = StudioActions()

    var body: some View {
        HStack(spacing: 9) {
            ForEach(item.actions) { action in
                StudioHover(key: "studio:\(item.id):\(action.id)") { over in
                    Button { actions.act(item, action) } label: { Text(action.title) }
                        .buttonStyle(StudioButton(isPrimary: action.isPrimary, isOver: over && !action.isOff))
                        .disabled(action.isOff).opacity(action.isOff ? 0.45 : 1).help(action.help ?? "").accessibilityHint(action.help ?? "")
                        .overlay(alignment: .topTrailing) {
                            if let key = action.key {
                                Text(key).font(.system(size: 10.5, weight: .semibold)).tracking(1).foregroundStyle(StudioInk.key)
                                    .padding(.leading, 6).padding(.trailing, 5).padding(.vertical, 3)
                                    .background(StudioInk.chip, in: .rect(cornerRadius: 6))
                                    .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(StudioInk.key.opacity(0.4), lineWidth: 1) }
                                    .offset(x: 5, y: -9).opacity(keys.areShown ? 1 : 0).allowsHitTesting(false).accessibilityHidden(true)
                            }
                        }
                }
            }
        }
        .fixedSize()
        // Room for the key marks, which stand over the buttons' corners.
        .padding(EdgeInsets(top: 12, leading: 0, bottom: 4, trailing: 12))
    }
}

struct StudioButton: ButtonStyle {
    var isPrimary: Bool
    var isOver: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(StudioFont.system(14, 600)).foregroundStyle(isPrimary ? StudioInk.keyInk : StudioInk.buttonInk)
            .padding(.horizontal, 16).frame(height: 36)
            .background(isPrimary ? (isOver ? StudioInk.keyOver : StudioInk.key) : (isOver ? StudioInk.buttonOver : StudioInk.button), in: .rect(cornerRadius: 11, style: .circular))
            .overlay { if !isPrimary { RoundedRectangle(cornerRadius: 11, style: .circular).strokeBorder(StudioInk.edge, lineWidth: 1) } }
            .contentShape(.rect(cornerRadius: 11))
            .scaleEffect(configuration.isPressed ? 0.965 : 1)
            .animation(.spring(response: 0.16, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

/// The two marks in the top row.
struct StudioTopMark: View {
    var kind: StudioGlyph.Kind, label: String
    /// What it opens is open.
    var isOn = false
    var run: () -> Void
    var body: some View {
        StudioHover(key: "studio:\(label)") { over in
            Button(action: run) {
                StudioGlyph(kind: kind).foregroundStyle(over ? .white : StudioInk.icon).frame(width: 34, height: 28)
                    .background(Color.white.opacity(over || isOn ? 0.09 : 0), in: .rect(cornerRadius: 9)).contentShape(.rect)
            }
            .buttonStyle(.plain).accessibilityLabel(label)
        }
    }
}
