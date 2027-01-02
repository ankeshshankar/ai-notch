import AppKit
import SwiftUI

// The dashboard kit: the shared look of every dashboard page.
//
// The look
// - One quiet surface. Depth is one step of lightness and a hairline; never a gradient or a shadow (only what floats
//   over the page has one: a hover card, a sheet).
// - One panel level. A page is `.dkPanel()` blocks 12 apart; inside a panel, groups are parted by space or a hairline
//   (`.dkRule()`), never by another panel. What a question acts on (a command, a diff) stands in a `.dkWell()`.
// - One left edge: the page's title, its panels and their rows start on the same lines.
// - Rows keep their height (`DK.row`). Room that is left stays empty inside the last panels, which end where the page
//   ends; it is never shared out among the rows.
// - Nothing lies on a line of text or a row: a list too long for its room ends above a strip with its "More below".
// - Colour says a state and always comes with a mark or a word. The accent is lamp light: the main button.
// - Behind the panels stands the sky (`DashSky`), dark blue by night and pale by day; the light in it is the lamps' warm one.
//
// How to use it
// - Colours: `DK.ink1/2/3` for text, `DK.window`, `DK.card`, `DK.hair`, `DK.raised`, and `DKTone` for a state (waiting,
//   working, done, failed, idle). Each one follows the system: light, dark and Increase Contrast. Never write a colour in a page.
// - Type: `.font(.dk(.heading))` and so on; measure it with `DKFit.width(_:_: DKType)`. Sizes live in `DKType` and nowhere
//   else; nothing is under 11 or heavier than semibold.
// - `@Environment(\.dkSmall)` is true when the page has under `DK.smallWidth` points (a narrow window).
//     VStack(alignment: .leading, spacing: 8) { DKHeading("To review", count: 2); ... }.dkPanel()
// - A row is a `Button` in `PageRowStyle` (PageParts.swift); a list row's button is `DKRowButton`; the hover card is `DashTag`.
// - Buttons: `.buttonStyle(.dk)` or `.buttonStyle(.dkMain)`, with `height:` and `fill:` when the default does not suit.
//   One main button on a page at most: the answer to what waits.
// - A choice among a few (a time range) is `DKSegments`.
// - A repository is called `RepoName.shown(_:)`, never by its folder's or its address's letters.
// - Text that may be too long: `DKWords` drops whole words and keeps the full text on hover; in a bar of known width ask
//   `DKFit.words(_:width:size:height:)`, and draw nothing when it answers nil. Never let the system cut a word.
// - A source that did not load or is old: `DKSourceNote(state)`. A failed or unread source is never a zero or an empty list.
// - Motion: the springs of DashMotion.swift, none written in a page. A loop is `DKMark(.working)` (a LoopLayer); never a
//   `TimelineView(.animation)`.
// Pictures of every part: `AINotch --dashboard-render kit <out.png> [--light] [--contrast]`. Checks: `AINotch --dashboard-kit-check`.

/// Colours and measures.
enum DK {
    // MARK: Colours

    /// A colour with a value for each appearance; Increase Contrast may have its own.
    static func dynamic(light: NSColor, dark: NSColor, lightContrast: NSColor? = nil, darkContrast: NSColor? = nil) -> NSColor {
        NSColor(name: nil) { look in
            let known: [NSAppearance.Name] = [.accessibilityHighContrastDarkAqua, .accessibilityHighContrastAqua, .darkAqua, .aqua]
            let name = known.contains(look.name) ? look.name : look.bestMatch(from: known) ?? .aqua
            let isDark = name == .darkAqua || name == .accessibilityHighContrastDarkAqua
            guard showsContrast || name == .accessibilityHighContrastDarkAqua || name == .accessibilityHighContrastAqua else { return isDark ? dark : light }
            return isDark ? darkContrast ?? dark : lightContrast ?? light
        }
    }
    /// For pictures and checks: those two appearances exist only while the user has Increase Contrast on; asked for by
    /// name they are the plain ones.
    nonisolated(unsafe) static var showsContrast = false
    static func hex(_ v: Int) -> NSColor { rgb(Double(v >> 16 & 255) / 255, Double(v >> 8 & 255) / 255, Double(v & 255) / 255) }
    private static func rgb(_ r: Double, _ g: Double, _ b: Double) -> NSColor { NSColor(srgbRed: r, green: g, blue: b, alpha: 1) }
    /// Black on light, white on dark, at an opacity for each; Increase Contrast adds to both.
    static func inkNS(light: Double, dark: Double, contrast: Double = 0.18) -> NSColor {
        dynamic(light: .black.withAlphaComponent(light), dark: .white.withAlphaComponent(dark),
                lightContrast: .black.withAlphaComponent(min(1, light + contrast)), darkContrast: .white.withAlphaComponent(min(1, dark + contrast)))
    }
    static func ink(_ a: Double) -> Color { Color(nsColor: inkNS(light: a, dark: a)) }

    /// Titles, then supporting text, then quiet text.
    static let ink1 = Color(nsColor: dynamic(light: hex(0x14171a), dark: hex(0xeceae6), lightContrast: .black, darkContrast: .white))
    static let ink2 = Color(nsColor: dynamic(light: hex(0x3f474e), dark: hex(0xb9bec3), lightContrast: hex(0x1d2226), darkContrast: hex(0xe2e5e8)))
    static let ink3 = Color(nsColor: dynamic(light: hex(0x575f66), dark: hex(0x979ea5), lightContrast: hex(0x2f363b), darkContrast: hex(0xcdd2d6)))
    /// Every line: around a panel, between rows.
    static let hair = Color(nsColor: inkNS(light: 0.10, dark: 0.10, contrast: 0.37))
    /// Under the sky, and in its place where there is none (Increase Contrast, Setup).
    static let window = Color(nsColor: dynamic(light: hex(0xe3e7ea), dark: hex(0x0a0e14)))
    /// A pane on the sky: a little of it shows through by night.
    static let card = Color(nsColor: dynamic(light: hex(0xf7f8f8), dark: hex(0x14181c).withAlphaComponent(0.92), lightContrast: .white, darkContrast: hex(0x101418)))
    /// A control or a well on a panel, then with the pointer on it, then pressed.
    static let raised = Color(nsColor: inkNS(light: 0.04, dark: 0.05, contrast: 0.03))
    static let hover = Color(nsColor: inkNS(light: 0.07, dark: 0.09, contrast: 0.05))
    static let pressed = Color(nsColor: inkNS(light: 0.11, dark: 0.13, contrast: 0.07))
    /// The picked one among a few.
    static let selected = Color(nsColor: dynamic(light: .white, dark: .white.withAlphaComponent(0.14), darkContrast: .white.withAlphaComponent(0.30)))
    /// The search field, on the window and not on a panel.
    static let field = Color(nsColor: dynamic(light: .white, dark: hex(0x14181c), darkContrast: hex(0x1c2126)))
    static let popover = Color(nsColor: dynamic(light: hex(0xfbfbfa), dark: hex(0x171b20)))
    /// Under what floats, and only there.
    static let shadow = Color(nsColor: dynamic(light: .black.withAlphaComponent(0.16), dark: .black.withAlphaComponent(0.40)))
    /// The main button, and its words.
    static let main = Color(nsColor: dynamic(light: hex(0x2a211b), dark: hex(0xf4d9ae), lightContrast: .black, darkContrast: hex(0xffeccd)))
    static let mainHover = Color(nsColor: dynamic(light: hex(0x3a2f27), dark: hex(0xffe7c2)))
    static let mainPressed = Color(nsColor: dynamic(light: hex(0x120d0a), dark: hex(0xdcc196)))
    static let onMain = Color(nsColor: dynamic(light: hex(0xf3ebe2), dark: hex(0x24170a)))

    // The bar with the pages, and the ring around what the keyboard is on.
    static let nav = Color(nsColor: dynamic(light: hex(0x3f474e), dark: hex(0x9aa1a8), lightContrast: hex(0x1d2226), darkContrast: hex(0xd5dade)))
    static let navOn = Color(nsColor: dynamic(light: hex(0x14171a), dark: .white))
    static let navCount = Color(nsColor: dynamic(light: hex(0x14171a), dark: hex(0xc3c8cc)))
    static let navNeed = Color(nsColor: dynamic(light: hex(0x8a3f00), dark: hex(0xffc36b)))
    static let navBad = Color(nsColor: dynamic(light: hex(0xa02218), dark: hex(0xff8a86)))
    static let navLine = Color(nsColor: dynamic(light: hex(0xb86a1c), dark: hex(0xf3cf98)))
    static let ring = Color(nsColor: dynamic(light: hex(0x9a5510), dark: hex(0xf3d7a8)))

    static let amber = Color(nsColor: dynamic(light: hex(0x8a3f00), dark: hex(0xffcb82), lightContrast: hex(0x662d00), darkContrast: hex(0xffd9a0)))
    static let green = Color(nsColor: dynamic(light: hex(0x146c3a), dark: hex(0x8fdcab), lightContrast: hex(0x0a4d27), darkContrast: hex(0xb4f0ca)))
    static let red = Color(nsColor: dynamic(light: hex(0xa02218), dark: hex(0xff9a92), lightContrast: hex(0x7c120a), darkContrast: hex(0xffbdb7)))
    static let blueNS = dynamic(light: rgb(0.15, 0.38, 0.79), dark: rgb(0.431, 0.627, 0.949), lightContrast: rgb(0.06, 0.26, 0.63), darkContrast: rgb(0.60, 0.77, 1))
    static let blue = Color(nsColor: blueNS)

    // Bars: the step running now, an earlier one, a wait, a failure, a finished release.
    static let now = Color(nsColor: dynamic(light: rgb(0.17, 0.41, 0.80), dark: rgb(0.247, 0.447, 0.816)))
    static let past = Color(nsColor: dynamic(light: rgb(0.80, 0.87, 0.97), dark: rgb(0.153, 0.251, 0.420), lightContrast: rgb(0.64, 0.76, 0.94)))
    static let onPast = Color(nsColor: dynamic(light: rgb(0.07, 0.18, 0.38), dark: .white.withAlphaComponent(0.88)))
    static let wait = Color(nsColor: rgb(0.890, 0.651, 0.306))
    static let onWait = Color.black.opacity(0.85)
    static let redBar = Color(nsColor: rgb(0.710, 0.278, 0.298))
    static let greenBar = Color(nsColor: dynamic(light: rgb(0.78, 0.91, 0.83), dark: rgb(0.137, 0.337, 0.235)))
    static let onGreenBar = Color(nsColor: dynamic(light: rgb(0.03, 0.27, 0.14), dark: .white.withAlphaComponent(0.92)))

    // MARK: Measures

    /// With less room than this a page takes its small sizes.
    static let smallWidth: CGFloat = 1030
    /// Between two panels.
    static let gap: CGFloat = 12
    static func pageSide(_ small: Bool) -> CGFloat { small ? 16 : 20 }
    static func pageBottom(_ small: Bool) -> CGFloat { small ? 16 : 20 }
    /// What stands over every page: the bar with the pages, and a little air under it.
    static let bar: CGFloat = 64
    /// The title bar with the window's three buttons, which have their middle 26 points down. Setup has only that.
    static let titleBar: CGFloat = 52
    /// A row of a list.
    static func row(_ small: Bool) -> CGFloat { small ? 32 : 36 }
    /// A panel, then a control or a well in it. What is round inside something round takes its radius less the gap.
    static let panelRadius: CGFloat = 12, controlRadius: CGFloat = 8
}

/// Every text size of the dashboard: 20, 17, 13, 12 and 11.
enum DKType: CaseIterable {
    /// The page's name in the bar.
    case page
    /// A panel's question or verdict.
    case title, titleSmall
    /// A panel's heading; its count.
    case heading, count
    /// A row's name, the text beside it, body text.
    case row, rowSub, body
    /// The line over a title: the chat's name, then its age.
    case cardName, cardAge
    /// A lane's name and state; the axis; the legend; the time at the right.
    case laneName, laneState, axis, axisNow, legend, laneTime
    /// Commands.
    case mono

    var size: CGFloat {
        switch self {
        case .page: 20
        case .title: 17
        case .titleSmall: 15
        case .heading, .count, .row, .body, .cardName, .laneName: 13
        case .cardAge, .rowSub, .laneState, .laneTime, .mono: 12
        case .axis, .axisNow, .legend: 11
        }
    }
    private var isStrong: Bool { switch self { case .page, .title, .titleSmall, .heading, .axisNow: true; default: false } }
    private var isMedium: Bool { switch self { case .row, .cardName, .laneName: true; default: false } }
    var weight: Font.Weight { isStrong ? .semibold : isMedium ? .medium : .regular }
    /// The same weight, to measure with.
    var ns: NSFont.Weight { isStrong ? .semibold : isMedium ? .medium : .regular }
}

extension Font {
    static func dk(_ t: DKType) -> Font {
        t == .mono ? .system(size: t.size, design: .monospaced) : .system(size: t.size, weight: t.weight).monospacedDigit()
    }
}

/// What a thing is doing. A tone always comes with its mark or a word: colour is only the second signal.
enum DKTone: Equatable, Sendable {
    case waiting, working, done, failed, idle

    /// Text and marks.
    var color: Color {
        switch self {
        case .waiting: DK.amber
        case .working: DK.blue
        case .done: DK.green
        case .failed: DK.red
        case .idle: DK.ink3
        }
    }
    /// The word VoiceOver reads for the mark.
    var word: String {
        switch self {
        case .waiting: "Waiting for you"
        case .working: "Working"
        case .done: "Finished"
        case .failed: "Failed"
        case .idle: "Idle"
        }
    }
}

private struct DKSmallKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    /// The page has less room than `DK.smallWidth`: rows, columns and margins take their small sizes.
    var dkSmall: Bool {
        get { self[DKSmallKey.self] }
        set { self[DKSmallKey.self] = newValue }
    }
}
