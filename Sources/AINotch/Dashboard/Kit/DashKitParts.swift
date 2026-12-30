import NotchCore
import AppKit
import SwiftUI

// The kit's views. The note on how to use them is in DashKit.swift.

// MARK: Surfaces

private struct DKPanel: ViewModifier {
    var h: CGFloat, v: CGFloat
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: DK.panelRadius, style: .continuous)
        content.padding(.horizontal, h).padding(.vertical, v)
            .background(DK.card, in: shape)
            .overlay(shape.strokeBorder(DK.hair, lineWidth: 1).allowsHitTesting(false))
    }
}

extension View {
    /// A block of the page. There is no second level: nothing inside one is a panel again.
    func dkPanel(h: CGFloat = 16, v: CGFloat = 14) -> some View { modifier(DKPanel(h: h, v: v)) }
    /// What a question is about, inside a panel: a command, a diff, a field.
    func dkWell(radius: CGFloat = DK.controlRadius) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return background(DK.raised, in: shape).overlay(shape.strokeBorder(DK.hair, lineWidth: 1).allowsHitTesting(false))
    }
    /// What floats over the page and waits for an answer.
    func dkSheet() -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return background(shape.fill(DK.popover).shadow(color: DK.shadow, radius: 24, y: 10)).overlay(shape.strokeBorder(DK.hair, lineWidth: 1).allowsHitTesting(false))
    }
    /// A hairline above.
    func dkRule(_ on: Bool = true) -> some View { overlay(alignment: .top) { if on { Rectangle().fill(DK.hair).frame(height: 1) } } }
}

/// Between two columns of one panel.
struct DKColumnRule: View {
    /// On each side of the line.
    var gap: CGFloat = 16
    var body: some View { Rectangle().fill(DK.hair).frame(width: 1).padding(.horizontal, gap).accessibilityHidden(true) }
}

// MARK: Headings and rows

/// A section's name and how many it holds. Pass nil when the number is not known: no number is drawn, never a zero.
struct DKHeading: View {
    let title: String
    var count: Int?
    var note: String?
    init(_ title: String, count: Int? = nil, note: String? = nil) { self.title = title; self.count = count; self.note = note }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title).font(.dk(.heading)).foregroundStyle(DK.ink1).fixedSize()
            if let count { Text("\(count)").font(.dk(.count)).foregroundStyle(DK.ink3).fixedSize() }
            if let note { Spacer(minLength: 0); Text(note).font(.dk(.rowSub)).foregroundStyle(DK.ink3).fixedSize() }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([title, count.map(String.init), note].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(.isHeader)
    }
}

// MARK: Marks and meters

/// A state's sign: a hand, a turning arc, a tick, a cross, a dot.
struct DKMark: View {
    let tone: DKTone
    var size: CGFloat
    /// Another mark of the same tone, as the clock of an agent that looks stuck. What it says is then in the words beside it.
    var symbol: String?
    @Environment(\.accessibilityReduceMotion) private var reduce
    init(_ tone: DKTone, size: CGFloat = 15, symbol: String? = nil) { self.tone = tone; self.size = size; self.symbol = symbol }

    @ViewBuilder var body: some View {
        if let symbol { Image(systemName: symbol).font(.system(size: size)).foregroundStyle(tone.color).frame(width: size, height: size).accessibilityHidden(true) } else { mark }
    }
    private var mark: some View {
        Group {
            switch tone {
            case .working:
                ZStack {
                    Circle().strokeBorder(DK.blue.opacity(0.25), lineWidth: size * 0.13)
                    LoopLayer(kind: .spinner(lineWidth: size * 0.13), color: DK.blueNS, animated: !reduce)
                }
            case .waiting: Image(systemName: "hand.raised.fill").font(.system(size: size * 0.92)).foregroundStyle(DK.amber)
            case .done: Image(systemName: "checkmark.circle.fill").font(.system(size: size)).foregroundStyle(DK.green)
            case .failed: Image(systemName: "xmark.circle.fill").font(.system(size: size)).foregroundStyle(DK.red)
            case .idle: Circle().fill(DK.ink3).frame(width: size * 0.4, height: size * 0.4)
            }
        }
        .frame(width: size, height: size)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tone.word)
    }
}

/// How much of something is used: a limit, a rollout, a run's progress.
struct DKMeter: View {
    var fraction: Double
    var tone: DKTone?
    var label: String
    var height: CGFloat = 6

    var body: some View {
        let p = min(max(fraction, 0), 1)
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule(style: .circular).fill(DK.ink(0.12))
                Capsule(style: .circular).fill(tone?.color ?? DK.ink(0.80)).frame(width: p == 0 ? 0 : max(height, g.size.width * p))
            }
        }
        .frame(height: height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue("\(Int((p * 100).rounded())) percent")
    }
}

// MARK: Buttons, chips, choices

/// A link: words in the one colour that means "this opens something", with a symbol before them where it helps.
struct DKLink: View {
    let text: String
    var symbol: String?
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled
    init(_ text: String, symbol: String? = nil, action: @escaping () -> Void) { self.text = text; self.symbol = symbol; self.action = action }
    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let symbol { Image(systemName: symbol).font(.system(size: 10, weight: .semibold)).accessibilityHidden(true) }
                Text(text).font(.dk(.rowSub)).fontWeight(.medium)
            }
            .foregroundStyle(isEnabled ? DK.blue : DK.ink3).fixedSize().contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// The button at the right of a row; every one in a list has the same width. `subject` is the row it acts on, for VoiceOver.
struct DKRowButton: View {
    let title: String
    let subject: String
    var width: CGFloat = 78
    let action: () -> Void
    init(_ title: String, of subject: String, width: CGFloat = 78, action: @escaping () -> Void) { self.title = title; self.subject = subject; self.width = width; self.action = action }

    var body: some View {
        Button(action: action) { Text(title) }.buttonStyle(.dk(height: 26, size: 12, fill: true)).frame(width: width)
            .accessibilityLabel("\(title): \(subject)")
    }
}

/// What a prompt is about, letter by letter: the lines that fit, cut by the caller; VoiceOver always reads all of it.
struct DKCommand: View {
    let lines: [String]
    let whole: String
    let isFile: Bool
    init(_ lines: [String], of whole: String, isFile: Bool = false) { self.lines = lines; self.whole = whole; self.isFile = isFile }
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Image(systemName: isFile ? "doc.text" : "terminal").font(.system(size: 11)).foregroundStyle(DK.ink3)
            VStack(alignment: .leading, spacing: 1) {
                ForEach(Array(lines.enumerated()), id: \.offset) { Text(verbatim: $0.element).font(.dk(.mono)).foregroundStyle(DK.ink(0.88)).lineLimit(1).fixedSize() }
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 5)
        .dkWell()
        .accessibilityElement(children: .ignore).accessibilityLabel(whole).accessibilityAddTraits(.isStaticText)
    }
}

/// A small word with a tone: a branch, a place, a state.
struct DKChip: View {
    let text: String
    var tone: DKTone?
    init(_ text: String, tone: DKTone? = nil) { self.text = text; self.tone = tone }
    private static let size: CGFloat = 11
    static func width(_ text: String) -> CGFloat { ceil(DKFit.width(text, size, .medium)) + 14 }
    var body: some View {
        Text(text).font(.system(size: Self.size, weight: .medium)).monospacedDigit().lineLimit(1).fixedSize()
            .foregroundStyle(tone?.color ?? DK.ink2)
            .padding(.horizontal, 7).frame(height: 19)
            .background((tone?.color ?? DK.ink1).opacity(tone == nil ? 0.07 : 0.10), in: .rect(cornerRadius: 6, style: .continuous))
    }
}

/// One choice among a few: a time range, a look. Left and right arrows move it when it has the keyboard.
struct DKSegments<Value: Hashable>: View {
    let label: String
    let items: [(value: Value, title: String)]
    @Binding var selection: Value
    var height: CGFloat = 22
    var pad: CGFloat = 12
    @FocusState private var focused: Bool
    /// Not after a click.
    @State private var hasRing = false
    @Namespace private var pick
    private let inner = RoundedRectangle(cornerRadius: DK.controlRadius - 2, style: .continuous)

    var body: some View {
        HStack(spacing: 2) {
            ForEach(items, id: \.value) { item in
                let on = item.value == selection
                Button { selection = item.value } label: {
                    Text(item.title).font(.system(size: 12, weight: .medium)).fixedSize()
                        .foregroundStyle(on ? DK.ink1 : DK.ink2)
                        .padding(.horizontal, pad).frame(height: height)
                        .background { if on { inner.fill(DK.selected).overlay(inner.strokeBorder(DK.hair, lineWidth: 1)).matchedGeometryEffect(id: "on", in: pick) } }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusable(false)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .animation(.dashPress, value: selection)
        .padding(2)
        .dkWell()
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .overlay { if focused, hasRing { RoundedRectangle(cornerRadius: DK.controlRadius + 2, style: .continuous).strokeBorder(Color(nsColor: .keyboardFocusIndicatorColor), lineWidth: 3).padding(-2) } }
        .onChange(of: focused) { hasRing = focused && !PageFocus.isByMouse }
        .onMoveCommand { hasRing = true; move($0) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }

    private func move(_ d: MoveCommandDirection) {
        guard let i = items.firstIndex(where: { $0.value == selection }) else { return }
        if d == .left, i > 0 { selection = items[i - 1].value }
        if d == .right, i + 1 < items.count { selection = items[i + 1].value }
    }
}

/// "2 more below": a scrolling list says what is out of sight, and a click goes there.
struct DKMorePill: View {
    /// The height of the strip it stands in under a list.
    static let strip: CGFloat = 26
    let text: String
    let action: () -> Void
    @State private var over = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) { Text(text).font(.system(size: 11, weight: .medium)).monospacedDigit(); PageChevron(size: 8) }
                .foregroundStyle(over ? DK.ink1 : DK.ink2).fixedSize()
                .padding(.horizontal, 10).frame(height: 20)
                .background(DK.popover, in: .rect(cornerRadius: 7, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(DK.hair, lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { over = $0 }
    }
}

// MARK: Sources

/// How a source's last read went. Nothing on a page may show a source's data without knowing this.
enum DKSource: Equatable, Sendable {
    /// Read lately.
    case fresh
    /// The first read is still going.
    case reading
    /// A good read, but an old one.
    case old(at: Double)
    /// The last read failed; `lastGood` is what still shows, if anything.
    case failed(reason: String, lastGood: Double?)
    /// Never set up.
    case off(reason: String)

    /// Data from this source may be shown (it may be old; the note says so).
    var hasData: Bool {
        switch self {
        case .fresh, .old: true
        case .failed(_, let last): last != nil
        case .reading, .off: false
        }
    }
    var isFresh: Bool { self == .fresh }

    /// The line for the page: short, and never an empty list in disguise.
    func text(_ what: String, clock: (Double) -> String = DKSource.clock) -> String? {
        switch self {
        case .fresh: nil
        case .reading: "Reading \(what)"
        case .old(let at): "Last read at \(clock(at))"
        case .failed(_, let last): "Could not load \(what)" + (last.map { ". Last read at \(clock($0))" } ?? "")
        case .off: "\(what.prefix(1).uppercased() + what.dropFirst()) not set up"
        }
    }
    var reason: String? {
        switch self {
        case .failed(let r, _), .off(let r): r.isEmpty ? nil : r
        default: nil
        }
    }

    static func clock(_ t: Double) -> String {
        let d = Date(timeIntervalSince1970: t)
        return Calendar.current.isDateInToday(d) ? ClockTime.at(t) : ClockTime.at(t) + ", " + d.formatted(.dateTime.day().month(.abbreviated))
    }
}

/// "Could not load pull requests. Last read at 3:12 PM", with the reason on hover and a way to read again.
struct DKSourceNote: View {
    /// Over a headline the way to read again is a button; in a narrow list it stands under the words.
    enum Place { case line, headline, list }
    let source: DKSource
    let what: String
    var place = Place.line
    var retry: (() -> Void)?
    init(_ source: DKSource, what: String, place: Place = .line, retry: (() -> Void)? = nil) { self.source = source; self.what = what; self.place = place; self.retry = retry }

    var body: some View {
        if let text = source.text(what) {
            let row = place == .list ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(spacing: place == .headline ? 8 : 0))
            row {
                HStack(alignment: .firstTextBaseline, spacing: place == .headline ? 8 : 7) {
                    mark.alignmentGuide(.firstTextBaseline) { $0[.bottom] - 2.5 }
                    Text(text).font(.page(place == .headline ? 13 : 12)).foregroundStyle(PageInk.line).lineLimit(place == .headline ? 1 : nil).fixedSize(horizontal: place == .headline, vertical: true)
                }
                if let retry, source != .reading, source.isSetUp {
                    if place == .headline { Button("Read again", action: retry).buttonStyle(.page(24)) }
                    // As high and as wide as its words, so the lines keep their places and their right edge.
                    else { Button("Read again", action: retry).buttonStyle(.words(12)).padding(.leading, place == .list ? -7 : 0).padding(.trailing, -7).padding(.vertical, -2.5) }
                }
            }
            .help(source.reason ?? text)
            .accessibilityElement(children: .contain)
        }
    }
    @ViewBuilder private var mark: some View {
        let size: CGFloat = place == .headline ? 15 : 13
        switch source {
        case .reading: DashSpinner(size: 11)
        // Over a headline an old reading is what is wrong.
        case .failed,
             .old where place == .headline: DashIconView(icon: .trouble, size: size, weight: 1.6).foregroundStyle(PageInk.need)
        default: Image(systemName: "clock").font(.system(size: 11)).foregroundStyle(PageInk.quiet).accessibilityHidden(true)
        }
    }
}
