import AppKit
import NotchCore
import SwiftUI

/// One colour that resolves per appearance: the system's, live (or `--theme` in a preview).
func adaptive(light: NSColor, dark: NSColor) -> Color {
    Color(nsColor: adaptiveNS(light: light, dark: dark))
}

func adaptiveNS(light: NSColor, dark: NSColor) -> NSColor {
    NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light }
}

func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: r, green: g, blue: b, alpha: a)
}

func gray(_ w: CGFloat, _ a: CGFloat = 1) -> NSColor { NSColor(white: w, alpha: a) }

/// The dropped-down body's colours by role, each with a light and a dark value.
enum Palette {
    // The accent hues as they read on black. Tints behind tags use them in both themes.
    static let claudeHue = Color(red: 0.85, green: 0.47, blue: 0.34)
    /// Status, one set app-wide: running, queued (a grey ring), success, failed, waiting.
    static let runningHue = Color(red: 0x4C / 255, green: 0x9B / 255, blue: 1.0)
    static let queuedHue = Color(white: 0.62)
    static let waitingHue = Color(red: 1.0, green: 0xB3 / 255, blue: 0x40 / 255)
    static let doneHue = Color(red: 0x3F / 255, green: 0xD0 / 255, blue: 0x7A / 255)
    static let failedHue = Color(red: 1.0, green: 0x5A / 255, blue: 0x5F / 255)
    static let mcpHue = Color(red: 0.56, green: 0.52, blue: 0.91)
    /// One accent per source: EAS violet, PRs teal, Bitbucket blue, Linear indigo, Datadog purple,
    /// PostHog yellow, AI orange.
    static let easHue = Color(red: 0x9B / 255, green: 0x8C / 255, blue: 0xFF / 255)
    static let prHue = Color(red: 0x2F / 255, green: 0xD3 / 255, blue: 0xC6 / 255)
    static let bitbucketHue = Color(red: 0x3D / 255, green: 0x8B / 255, blue: 0xFF / 255)
    static let linearHue = Color(red: 0x7C / 255, green: 0x83 / 255, blue: 0xFF / 255)
    static let datadogHue = Color(red: 0xB0 / 255, green: 0x7C / 255, blue: 0xFF / 255)
    static let posthogHue = Color(red: 0xF6 / 255, green: 0xC3 / 255, blue: 0x43 / 255)
    static let aiHue = Color(red: 0xE8 / 255, green: 0x86 / 255, blue: 0x5A / 255)
    static let running = adaptive(light: rgb(0.10, 0.38, 0.85), dark: rgb(0x4C / 255, 0x9B / 255, 1.0))

    // Accents for text and marks, stepped darker on light for ≥ 4.5:1 on its cards.
    static let claudeNS = adaptiveNS(light: rgb(0.71, 0.33, 0.18), dark: rgb(0.85, 0.47, 0.34))
    static let claude = Color(nsColor: claudeNS)
    static let waiting = adaptive(light: rgb(0.60, 0.34, 0.0), dark: rgb(1.0, 0xB3 / 255, 0x40 / 255))
    static let done = adaptive(light: rgb(0.11, 0.50, 0.31), dark: rgb(0x3F / 255, 0xD0 / 255, 0x7A / 255))
    static let mcp = adaptive(light: rgb(0.36, 0.31, 0.79), dark: rgb(0.56, 0.52, 0.91))
    static let failedNS = adaptiveNS(light: rgb(0.78, 0.16, 0.14), dark: rgb(1.0, 0x5A / 255, 0x5F / 255, 0.9))
    static let failed = Color(nsColor: failedNS)
    static let bitbucket = adaptive(light: rgb(0.0, 0.32, 0.80), dark: rgb(0.40, 0.66, 1.0))

    // Text.
    static let ink = adaptive(light: gray(0.0, 0.88), dark: gray(1.0))
    static let ink2 = adaptive(light: gray(0.0, 0.72), dark: gray(1.0, 0.62))
    static let ink3 = adaptive(light: gray(0.0, 0.58), dark: gray(1.0, 0.42))

    // Surfaces: the body, the cards on it, and what sits on the cards.
    static let surface = adaptive(light: gray(0.94), dark: gray(0.0))
    /// The light tint in the glass body (Glass on); the dimming for small text sits under the glass.
    static let glassTint = adaptive(light: gray(1.0, 0.12), dark: gray(0.0, 0.20))
    static let card = adaptive(light: gray(1.0), dark: gray(1.0, 0.07))
    static let panel = adaptive(light: gray(1.0), dark: gray(1.0, 0.05))
    static let cardHover = adaptive(light: gray(0.0, 0.035), dark: gray(1.0, 0.05))
    static let hairline = adaptive(light: gray(0.0, 0.07), dark: gray(1.0, 0.0))
    static let subcard = adaptive(light: gray(0.0, 0.04), dark: gray(1.0, 0.07))
    static let inset = adaptive(light: gray(0.0, 0.04), dark: gray(0.0, 0.25))
    static let chip = adaptive(light: gray(0.0, 0.06), dark: gray(1.0, 0.08))
    static let track = adaptive(light: gray(0.0, 0.07), dark: gray(1.0, 0.07))
    /// The cut-out ring around the host badge: the row's own fill, opaque.
    static let badgeRing = adaptive(light: gray(1.0), dark: gray(0.0))
    static let badgeRingWaiting = adaptive(light: rgb(1.0, 0.94, 0.82), dark: gray(0.0))

    // Selected controls: the range in use, an open panel.
    static let selected = adaptive(light: gray(0.0, 0.82), dark: gray(1.0, 0.85))
    static let onSelected = adaptive(light: gray(1.0), dark: gray(0.0))
    static let onDone = adaptive(light: gray(1.0), dark: gray(0.0))

    // A waiting row, and the greens of bars and the contribution grid.
    static let waitingTint = adaptive(light: rgb(1.0, 0.94, 0.82), dark: rgb(1.0, 0xB3 / 255, 0x40 / 255, 0.16))
    /// The approval card on a waiting row: a step off the row's own tint.
    static let approvalCard = adaptive(light: gray(1.0, 0.75), dark: gray(0.0, 0.35))
    static let waitingEdge = adaptive(light: rgb(0.96, 0.65, 0.14, 0.45), dark: rgb(0.96, 0.65, 0.14, 0.0))
    /// A failed run the notch has not shown you yet, and the edge of any failed run.
    static let failedTint = adaptive(light: rgb(1.0, 0.93, 0.92), dark: rgb(1.0, 0.23, 0.19, 0.13))
    static let failedEdge = adaptive(light: rgb(0.86, 0.20, 0.16, 0.35), dark: rgb(1.0, 0.23, 0.19, 0.30))
    static let bar = adaptive(light: rgb(0.16, 0.62, 0.36), dark: rgb(0x3F / 255, 0xD0 / 255, 0x7A / 255, 0.8))
    static let grid = adaptive(light: rgb(0.16, 0.62, 0.36), dark: rgb(0x3F / 255, 0xD0 / 255, 0x7A / 255))

    // The review's activity lanes: one hue per kind of agent, stepped darker on light.
    static let laneLeadNS = adaptiveNS(light: gray(0.38), dark: rgb(0.90, 0.90, 0.91))
    static let laneCorrectnessNS = adaptiveNS(light: rgb(0.78, 0.34, 0.18), dark: rgb(0.94, 0.50, 0.35))
    static let lanePerfNS = adaptiveNS(light: rgb(0.70, 0.30, 0.62), dark: rgb(0.90, 0.58, 0.82))
    static let laneSecurityNS = adaptiveNS(light: rgb(0.40, 0.33, 0.86), dark: rgb(0.61, 0.55, 1.0))
    static let laneDataNS = adaptiveNS(light: rgb(0.08, 0.44, 0.80), dark: rgb(0.31, 0.66, 1.0))
    static let laneTestsNS = adaptiveNS(light: rgb(0.64, 0.44, 0.0), dark: rgb(0.95, 0.73, 0.29))
    static let laneCompatNS = adaptiveNS(light: rgb(0.0, 0.52, 0.47), dark: rgb(0.24, 0.78, 0.72))
    static let laneConventionsNS = adaptiveNS(light: rgb(0.78, 0.22, 0.52), dark: rgb(0.95, 0.48, 0.72))
    static let laneFinalNS = adaptiveNS(light: rgb(0.52, 0.27, 0.84), dark: rgb(0.72, 0.52, 1.0))
    static let laneOtherNS = adaptiveNS(light: gray(0.45), dark: gray(0.70))
    /// A lane's own background, a step off the panel.
    static let lane = adaptive(light: gray(0.0, 0.035), dark: gray(1.0, 0.035))
    /// The live dot in the activity header.
    static let liveNS = adaptiveNS(light: rgb(0.11, 0.50, 0.31), dark: rgb(0.30, 0.76, 0.54))
}

/// The type scale: eight steps, the only place a point size is written. Each is a function so a
/// weight, a monospaced design or monospaced digits (for numbers that line up) ride along:
/// `Typo.label(.semibold)`, `Typo.label(mono: true)`, `Typo.figure(.bold, digits: true)`.
/// Pixel-drawn things (the pet, layer geometry) keep their own sizes.
enum Typo {
    enum Step: CGFloat, CaseIterable {
        /// Tiny glyphs: chevrons, tag corners.
        case micro = 8
        /// Counters, small tags, icons in chips.
        case caption = 9
        /// Secondary text, chips, metadata, footer.
        case label = 10
        /// Row text and most body copy.
        case body = 11
        /// Emphasised rows, the empty-state lines.
        case subtitle = 12
        /// Section headers, row titles.
        case title = 13
        /// Figures in the panels.
        case figure = 16
        /// Hero figures.
        case figureLarge = 22
    }

    static func font(_ step: Step, _ weight: Font.Weight = .regular, mono: Bool = false, digits: Bool = false) -> Font {
        let font = Font.system(size: step.rawValue, weight: weight, design: mono ? .monospaced : .default)
        return digits ? font.monospacedDigit() : font
    }
    static func micro(_ weight: Font.Weight = .regular, mono: Bool = false, digits: Bool = false) -> Font { font(.micro, weight, mono: mono, digits: digits) }
    static func caption(_ weight: Font.Weight = .regular, mono: Bool = false, digits: Bool = false) -> Font { font(.caption, weight, mono: mono, digits: digits) }
    static func label(_ weight: Font.Weight = .regular, mono: Bool = false, digits: Bool = false) -> Font { font(.label, weight, mono: mono, digits: digits) }
    static func body(_ weight: Font.Weight = .regular, mono: Bool = false, digits: Bool = false) -> Font { font(.body, weight, mono: mono, digits: digits) }
    static func subtitle(_ weight: Font.Weight = .regular, mono: Bool = false, digits: Bool = false) -> Font { font(.subtitle, weight, mono: mono, digits: digits) }
    static func title(_ weight: Font.Weight = .regular, mono: Bool = false, digits: Bool = false) -> Font { font(.title, weight, mono: mono, digits: digits) }
    static func figure(_ weight: Font.Weight = .regular, mono: Bool = false, digits: Bool = false) -> Font { font(.figure, weight, mono: mono, digits: digits) }
    static func figureLarge(_ weight: Font.Weight = .regular, mono: Bool = false, digits: Bool = false) -> Font { font(.figureLarge, weight, mono: mono, digits: digits) }
}

/// The top row sits on the black hardware notch in every theme, so it keeps light-on-black.
enum Strip {
    static let ink = Color.white
    static let ink2 = Color.white.opacity(0.62)
    static let ink3 = Color.white.opacity(0.42)
    static let claude = Palette.claudeHue
    static let claudeNS = rgb(0.85, 0.47, 0.34)
    static let waiting = Palette.waitingHue
    static let waitingNS = rgb(1.0, 0xB3 / 255, 0x40 / 255)
    static let failed = Palette.failedHue
    static let done = Palette.doneHue
    }

func elapsed(_ seconds: Double) -> String {
    let s = max(0, Int(seconds))
    if s < 60 { return "\(s)s" }
    let m = s / 60
    if m < 60 { return "\(m)m\(String(format: "%02d", s % 60))s" }
    return "\(m / 60)h\(String(format: "%02d", m % 60))m"
}

/// The notch's outline: flush with the top edge, rounded below.
struct NotchShape: Shape {
    var radius: CGFloat
    var animatableData: CGFloat {
        get { radius }
        set { radius = newValue }
    }

    func path(in rect: CGRect) -> Path {
        Path(UnevenRoundedRectangle(bottomLeadingRadius: radius, bottomTrailingRadius: radius, style: .continuous).path(in: rect).cgPath)
    }
}

struct RootView: View {
    // The stores are held, not observed: the collapsed strip redraws from `strip` (derived,
    // equatable values that change rarely), not on the session store's one-second clock. The
    // open list observes the stores it shows itself.
    let store: SessionStore
    let builds: BuildStore
    let prod: ProdStore
    let machine: MachineStore
    let vpn: VPNStore
    let reviews: ReviewStore
    @ObservedObject var strip: StripModel
    @ObservedObject var controller: NotchController
    @ObservedObject var effects = EffectsPrefs.shared
    @ObservedObject var motion = MotionPrefs.shared
    @ObservedObject var lid = LidAwake.shared
    /// Glass on, open, and Reduce Transparency off: the rows and panels become see-through fills.
    @Environment(\.notchGlass) private var glass
    /// The black edge left around the body's card.
    static let bezel: CGFloat = 5

    var body: some View {
        let g = controller.geometry
        let state: StripState = NotchFixture.strip.map { fixture in var s = fixture; if NotchFixture.hasReview { s.review = strip.state.review }; return s } ?? strip.state
        let petOn = effects.petOn
        let wingWidth = ClosedStrip.wing(state, petOn: petOn)
        let collapsedWidth = g.collapsedWidth(wing: wingWidth)
        let expanded = controller.isExpanded
        let width = g.queueWidth
        let status = ClosedStrip.status(state)
        VStack(spacing: 0) {
            // The strip: the pet and a few words on the left, the one status that needs you on the
            // right. It stays the same when the notch opens.
            HStack(spacing: 0) {
                LeftWing(input: LeftWingInput(text: ClosedStrip.leftText(state), pose: state.pose, petOn: petOn,
                                              animated: StripMotion.animated(calm: effects.calmUntilNeeded, reduceMotion: motion.reduce),
                                              spoken: ClosedStrip.spoken(state, lidAwake: lid.isActive)))
                    .equatable().frame(width: expanded ? nil : wingWidth, alignment: .leading)
                    .frame(maxWidth: expanded ? .infinity : nil, alignment: .leading)
                if !expanded { Color.clear.frame(width: g.notchWidth) }
                RightWing(status: status, open: { controller.toggleFromKeyboard() })
                    .equatable().frame(width: expanded ? nil : wingWidth, alignment: .trailing)
                    .frame(maxWidth: expanded ? .infinity : nil, alignment: .trailing)
            }
            .frame(height: g.notchHeight)

            if expanded {
                NotchBody(store: store, approvals: store.approvals, builds: builds, prod: prod, machine: machine, vpn: vpn, reviews: reviews, prLinks: reviews.sessionLinks,
                          controller: controller, isPinned: controller.isPinned, openPanel: controller.openPanel, maxHeight: g.maxHeight - Self.bezel)
                    .padding(.horizontal, Self.bezel)
                    .padding(.bottom, Self.bezel)
                    .frame(width: width)
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(Motion.bodyIn)
            }
        }
        .frame(width: expanded ? width : collapsedWidth)
        // Black in every theme: it is the hardware notch, grown, open too (glass is for chrome and controls).
        .background(NotchFill(glass: false, stripHeight: g.notchHeight, radius: 22))
        .overlay(AttentionGlow(kind: expanded ? nil : EffectGate.glow(attention: state.attention, calm: effects.calmUntilNeeded, style: effects.style),
                               animated: !motion.reduce, radius: 11))
        .clipShape(NotchShape(radius: expanded ? 22 : 11))
        // The light effects around the closed notch, outside its clip.
        .overlay(alignment: .top) {
            if !expanded {
                NotchEffects(pointer: controller.pointer,
                             size: CGSize(width: collapsedWidth, height: g.notchHeight),
                             mode: EffectGate.mode(style: effects.style, calm: effects.calmUntilNeeded, reduceMotion: motion.reduce, attention: state.attention,
                                                   busy: state.busy, onlyWhileWorking: effects.onlyWhileWorking),
                             accent: NotchEffects.accent(for: state.accent),
                             doneAt: state.lastDoneAt)
            }
        }
        .onGeometryChange(for: CGSize.self, of: { $0.size }) { size in
            controller.shapeSize = size
        }
        // The window is a fixed box; the shape hangs from its top centre.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(Motion.spring(0.24, 0.82), value: expanded)
        .animation(motion.reduce ? nil : .spring(response: 0.26, dampingFraction: 0.86), value: wingWidth)
    }

}

/// Sizes its one subview to its natural height up to `cap`, then gives it exactly `cap`: a
/// ScrollView inside hugs short content and scrolls long content, with no measuring pass.
struct CappedHeight: Layout {
    var cap: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let child = subviews.first else { return .zero }
        let natural = child.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        return CGSize(width: proposal.width ?? natural.width, height: min(natural.height, cap))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: bounds.height))
    }
}

/// A pulsing outline while something needs you: amber for a session that waits, red for a
/// failure or alert when the edge style is off. Still, at full strength, under Reduce Motion.
struct AttentionGlow: View {
    var kind: GlowKind?
    var animated: Bool
    var radius: CGFloat

    var body: some View {
        if let kind {
            LoopLayer(kind: .glow(radius: radius, lineWidth: 0.75), color: kind == .amber ? Strip.waitingNS : NSColor(srgbRed: 1.0, green: 0.36, blue: 0.32, alpha: 1), animated: animated)
                .allowsHitTesting(false)
        }
    }
}

/// A small rotating arc: something is running.
struct Spinner: View {
    var color: NSColor = Palette.claudeNS
    var size: CGFloat = 11

    var body: some View {
        LoopLayer(kind: .spinner(lineWidth: 2), color: color)
            .frame(width: size, height: size)
            .accessibilityLabel("Working")
    }
}

/// The footer's Quit: straight away when nothing is running; with sessions or builds going, the
/// first click asks (the label says what is running) and a second within five seconds quits.
struct QuitButton: View {
    var busy: String?
    @State private var confirming = false

    var body: some View {
        Button(confirming ? "Quit anyway?" : "Quit") {
            if busy == nil || confirming {
                NSApp.terminate(nil)
            } else {
                confirming = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 5) { confirming = false }
            }
        }
        .buttonStyle(.plain).font(Typo.label()).foregroundStyle(confirming ? Palette.failed : Palette.ink3)
        .help(confirming ? "Click again to quit. Running now: \(busy ?? "nothing")." : busy.map { "Quit AI Notch. Running now: \($0); you will be asked first." } ?? "Quit AI Notch")
        .accessibilityLabel(confirming ? "Quit anyway" : "Quit AI Notch")
        .onChange(of: busy) { _, now in if now == nil { confirming = false } }
    }
}

/// Claude Code's token use and its API-price cost, opened from the Usage button: a range, the
/// totals, and where it went (where Claude Code ran, which model).
struct UsagePanel: View {
    var usage: UsageSnapshot
    var now: Double
    var claudeLimits: ToolLimits?
    @State private var range = 1

    private static let ranges = ["Today", "30 days", "Lifetime"]
    private static let since: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "d MMM yyyy"
        return formatter
    }()

    var body: some View {
        let sinceDay: String? = range == 0 ? UsageScanner.day(of: now) : range == 1 ? UsageScanner.day(of: now - 29 * 86_400) : nil
        let total = sinceDay.map { usage.total(sinceDay: $0) } ?? usage.allTime
        let parts = usage.breakdown(sinceDay: sinceDay)
        VStack(alignment: .leading, spacing: 8) {
            LimitsBlock(claude: claudeLimits, codex: usage.codexLimits, now: now)
            HStack(spacing: 6) {
                Text("All AI tools").font(Typo.label(.semibold)).foregroundStyle(Palette.done)
                    .padding(.horizontal, 6).padding(.vertical, 1)
                    .background(Capsule().fill(Palette.doneHue.opacity(0.16)))
                Text("≈ API price").font(Typo.label()).foregroundStyle(Palette.ink3)
                InfoMark(text: usageNote)
                Spacer()
                ForEach(Self.ranges.indices, id: \.self) { index in
                    Button { range = index } label: {
                        Text(Self.ranges[index]).font(Typo.label(.semibold))
                            .foregroundStyle(range == index ? Palette.onSelected : Palette.ink2)
                            .padding(.horizontal, 7).padding(.vertical, 3)
                            .background(Capsule().fill(range == index ? Palette.selected : Palette.chip))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .ax("Range \(Self.ranges[index])", selected: range == index)
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(compactTokens(total.total)).font(Typo.figureLarge(.bold).monospacedDigit()).foregroundStyle(Palette.ink)
                Text("tokens").font(Typo.body()).foregroundStyle(Palette.ink3)
                Text(money(total.cost)).font(Typo.figure(.bold).monospacedDigit()).foregroundStyle(Palette.done)
                Spacer()
                if range == 2, let first = usage.earliestDay.flatMap(UsageScanner.date(of:)) {
                    Text("since \(Self.since.string(from: first))").font(Typo.label(.medium)).foregroundStyle(Palette.ink2)
                }
                if usage.isScanning { Text("counting…").font(Typo.label()).foregroundStyle(Palette.ink3) }
            }
            Text("in \(compactTokens(total.input)) · out \(compactTokens(total.output)) · cache write \(compactTokens(total.cacheWrite)) · cache read \(compactTokens(total.cacheRead))")
                .font(Typo.label().monospacedDigit()).foregroundStyle(Palette.ink3)
            breakdown("Tool", parts.bySource.map { (Self.sourceName($0.0), $0.1) }, total: total.cost)
            breakdown("Model", parts.byModel.map { (modelName($0.0), $0.1) }, total: total.cost)
            if case .unavailable(let reason) = usage.cursor {
                Text("Cursor usage unavailable: \(reason)").font(Typo.label()).foregroundStyle(Palette.ink3)
            } else if usage.cursor == .partial {
                Text("Cursor history incomplete").font(Typo.label()).foregroundStyle(Palette.ink3)
            }
        }
        .padding(10)
        .panelCard()
    }

    private var usageNote: String {
        var note = "Claude Code's transcripts, Codex's session logs, Qwen Code's chats, OpenCode's database and Cursor's dashboard usage events, each API request once (Claude's /stats counts a reply once per content block, about twice this). Claude at Anthropic's prices, others at LiteLLM's list (or the cost OpenCode recorded). Cursor's cost is the plan usage its dashboard counts, which on a Business plan is not money charged; Claude Code running inside Cursor stays under Claude Code. On a subscription this is the API-price value, not your bill."
        if range == 2 { note += " Lifetime starts at \(usage.earliestDay ?? "your oldest transcript")." }
        return note
    }

    static func sourceName(_ entrypoint: String) -> String {
        switch entrypoint {
        case "claude-vscode": return "Claude Code · editor"
        case "cli": return "Claude Code · terminal"
        case "sdk-ts", "sdk-py", "sdk-cli": return "Claude Code · Agent SDK"
        case "codex": return "Codex"
        case "opencode": return "OpenCode"
        case "qwen": return "Qwen Code"
        case "cursor": return "Cursor · plan usage"
        case "archived": return "Deleted transcripts"
        default: return entrypoint.capitalized
        }
    }

    /// Labelled rows with a bar for each one's share of the cost.
    private func breakdown(_ title: String, _ items: [(String, TokenTally)], total: Double) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(Typo.caption(.semibold)).foregroundStyle(Palette.ink3)
            ForEach(items.prefix(6), id: \.0) { name, tally in
                HStack(spacing: 8) {
                    Text(name).font(Typo.body()).foregroundStyle(Palette.ink.opacity(0.85)).lineLimit(1)
                        .frame(width: 190, alignment: .leading)
                    GeometryReader { proxy in
                        Capsule().fill(Palette.track)
                            .overlay(alignment: .leading) {
                                Capsule().fill(Palette.bar)
                                    .frame(width: max(3, proxy.size.width * (total > 0 ? tally.cost / total : 0)))
                            }
                    }
                    .frame(height: 6)
                    Text(compactTokens(tally.total)).font(Typo.label().monospacedDigit()).foregroundStyle(Palette.ink2)
                        .frame(width: 46, alignment: .trailing)
                    Text(money(tally.cost)).font(Typo.label(.semibold).monospacedDigit()).foregroundStyle(Palette.done)
                        .frame(width: 58, alignment: .trailing)
                }
            }
        }
    }
}

/// Code Claude Code wrote: a contribution grid of lines added per day, the day under the pointer,
/// and each repository's lines beside what was committed to git there.
struct CodePanel: View {
    var lines: [String: [String: LineTally]]
    var git: [String: [String: LineTally]]
    var now: Double
    @State private var hoveredDay: String?
    @Environment(\.hoverHub) private var hub

    private let weeks = 26
    private static let grid = "code-grid"
    private let cell: CGFloat = 11
    private let gap: CGFloat = 3

    private static let labelFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "EEE d MMM"
        return formatter
    }()

    var body: some View {
        let days = gridDays()
        let perDay = days.map { inRepos(lines[$0]) }
        let most = perDay.map(\.added).max() ?? 0
        let monthStart = UsageScanner.day(of: now - 29 * 86_400)
        let month = total(since: monthStart)
        let lifetime = total(since: nil)
        let gitMonth = gitTotal(since: monthStart)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                EngineTag(kind: .claude)
                Text("lines per day").font(Typo.label()).foregroundStyle(Palette.ink3)
                InfoMark(text: "From the edits in Claude Code's transcripts, subagents included, by git repository; files outside a repository are left out. Git counts every commit in those repositories, on any branch, by anyone and any tool, once each, without lockfiles.")
                Spacer()
            }
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                figure("30 days", month, git: gitMonth)
                figure(lifetimeLabel, lifetime, git: nil)
            }
            // Weeks run left to right, Monday to Sunday top to bottom, today last.
            HStack(alignment: .top, spacing: gap) {
                ForEach(0..<weeks, id: \.self) { week in
                    VStack(spacing: gap) {
                        ForEach(0..<7, id: \.self) { weekday in
                            let index = week * 7 + weekday
                            if index < days.count {
                                let day = days[index]
                                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                    .fill(shade(perDay[index].added, most: most))
                                    .overlay(RoundedRectangle(cornerRadius: 2.5).stroke(Palette.ink.opacity(day == hoveredDay ? 0.9 : day == days.last ? 0.45 : 0), lineWidth: 1))
                                    .frame(width: cell, height: cell)
                                    .onHover { inside in if inside, hub == nil { hoveredDay = day } }
                            } else {
                                Color.clear.frame(width: cell, height: cell)
                            }
                        }
                    }
                }
            }
            .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { frame in
                hub?.grids[Self.grid] = (frame, cell + gap)
            }
            .onDisappear { hub?.grids[Self.grid] = nil }
            .background {
                // In the notch the hub says which cell the pointer is over (onHover never fires there).
                if let hub {
                    GridHoverReader(hub: hub, grid: Self.grid) { cell in
                        let index = cell.column * 7 + cell.row
                        if cell.row < 7, index < days.count, hoveredDay != days[index] { hoveredDay = days[index] }
                    }
                }
            }
            dayLine(hoveredDay ?? days.last ?? "")
            repos(since: monthStart)
        }
        .padding(10)
        .panelCard()
    }

    /// "Lifetime · since 8 Sep": the first day any edit is on record.
    private var lifetimeLabel: String {
        guard let first = lines.filter({ !$0.value.isEmpty }).keys.min(), let date = UsageScanner.date(of: first) else { return "Lifetime" }
        let formatter = DateFormatter()
        formatter.dateFormat = "d MMM"
        return "Lifetime · since \(formatter.string(from: date))"
    }

    /// The grid's days, oldest first: whole weeks from a Monday, ending today.
    private func gridDays() -> [String] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.firstWeekday = 2
        let today = calendar.startOfDay(for: Date(timeIntervalSince1970: now))
        let weekday = (calendar.component(.weekday, from: today) + 5) % 7 // Monday 0 … Sunday 6
        guard let start = calendar.date(byAdding: .day, value: -(weeks - 1) * 7 - weekday, to: today) else { return [] }
        let count = (weeks - 1) * 7 + weekday + 1
        return (0..<count).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }.map { UsageScanner.day(of: $0.timeIntervalSince1970) }
    }

    private func inRepos(_ repos: [String: LineTally]?) -> LineTally {
        var sum = LineTally()
        for (repo, tally) in repos ?? [:] where !repo.isEmpty { sum.add(tally) }
        return sum
    }

    private func total(since day: String?) -> LineTally {
        var sum = LineTally()
        for (key, repos) in lines where day.map({ key >= $0 }) ?? true { sum.add(inRepos(repos)) }
        return sum
    }

    private func gitTotal(since day: String) -> LineTally {
        var sum = LineTally()
        for byDay in git.values { for (key, tally) in byDay where key >= day { sum.add(tally) } }
        return sum
    }

    /// One green, from the empty track to full, on a log scale so a quiet day still shows.
    private func shade(_ added: Int, most: Int) -> Color {
        guard added > 0, most > 0 else { return Palette.track }
        let level = log(Double(added) + 1) / log(Double(most) + 1)
        return Palette.grid.opacity(0.25 + 0.75 * level)
    }

    private func figure(_ label: String, _ tally: LineTally, git: LineTally?) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(Typo.caption(.semibold)).foregroundStyle(Palette.ink3)
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text("+\(compactTokens(tally.added))").font(Typo.figure(.bold).monospacedDigit()).foregroundStyle(Palette.done)
                Text("−\(compactTokens(tally.removed))").font(Typo.subtitle(.semibold).monospacedDigit()).foregroundStyle(Palette.failed)
                Text("\(compactTokens(tally.files)) edits").font(Typo.label()).foregroundStyle(Palette.ink3)
            }
            if let git, !git.isEmpty {
                Text("git +\(compactTokens(git.added)) −\(compactTokens(git.removed))")
                    .font(Typo.caption().monospacedDigit()).foregroundStyle(Palette.ink3)
            }
        }
    }

    private func dayLine(_ day: String) -> some View {
        let repos = (lines[day] ?? [:]).filter { !$0.key.isEmpty }.sorted { $0.value.added > $1.value.added }
        let tally = inRepos(lines[day])
        var committed = LineTally()
        for byDay in git.values { if let t = byDay[day] { committed.add(t) } }
        let date = UsageScanner.date(of: day).map { Self.labelFormatter.string(from: $0) } ?? day
        let names = repos.prefix(3).map { ($0.key as NSString).lastPathComponent }.joined(separator: ", ")
        return HStack(spacing: 6) {
            Text(date).font(Typo.label(.semibold)).foregroundStyle(Palette.ink.opacity(0.85))
            if tally.isEmpty {
                Text("No edits").font(Typo.label()).foregroundStyle(Palette.ink3)
            } else {
                Text("+\(tally.added) −\(tally.removed) · \(tally.files) edits · \(names)")
                    .font(Typo.label().monospacedDigit()).foregroundStyle(Palette.ink2).lineLimit(1)
            }
            Spacer(minLength: 4)
            if !committed.isEmpty {
                Text("git +\(compactTokens(committed.added)) −\(compactTokens(committed.removed))")
                    .font(Typo.label().monospacedDigit()).foregroundStyle(Palette.ink3).fixedSize()
            }
        }
    }

    /// The repositories Claude Code wrote the most in over 30 days, beside their git commits.
    private func repos(since day: String) -> some View {
        var byRepo: [String: LineTally] = [:]
        for (key, repos) in lines where key >= day {
            for (repo, tally) in repos where !repo.isEmpty { byRepo[repo, default: LineTally()].add(tally) }
        }
        let top = byRepo.sorted { $0.value.added > $1.value.added }.prefix(5)
        let most = top.first?.value.added ?? 1
        return VStack(alignment: .leading, spacing: 4) {
            Text("Repositories · 30 days").font(Typo.caption(.semibold)).foregroundStyle(Palette.ink3)
            ForEach(Array(top), id: \.key) { repo, tally in
                var committed = LineTally()
                let _ = git[repo].map { for (key, t) in $0 where key >= day { committed.add(t) } }
                HStack(spacing: 8) {
                    Text((repo as NSString).lastPathComponent).font(Typo.body()).foregroundStyle(Palette.ink.opacity(0.85)).lineLimit(1)
                        .frame(width: 150, alignment: .leading)
                    GeometryReader { proxy in
                        Capsule().fill(Palette.track).overlay(alignment: .leading) {
                            Capsule().fill(Palette.bar).frame(width: max(3, proxy.size.width * Double(tally.added) / Double(max(most, 1))))
                        }
                    }
                    .frame(height: 6)
                    Text("+\(compactTokens(tally.added)) −\(compactTokens(tally.removed))").font(Typo.label(.semibold).monospacedDigit()).foregroundStyle(Palette.done)
                        .frame(width: 84, alignment: .trailing)
                    Text(committed.isEmpty ? "git —" : "git +\(compactTokens(committed.added))").font(Typo.label().monospacedDigit()).foregroundStyle(Palette.ink3)
                        .frame(width: 62, alignment: .trailing)
                }
            }
        }
    }
}

/// How full a limit is, as a colour: calm, then amber from 70%, red from 90%.
private func limitColor(_ percent: Double) -> Color {
    percent >= 90 ? Palette.failed : percent >= 70 ? Palette.waiting : Palette.done
}

/// "in 1h12m" within a day, else "Wed 21:30".
private func resetText(_ time: Double?, now: Double) -> String {
    guard let time else { return "" }
    if time <= now { return "reset" }
    if time - now < 86_400 { return "resets in \(elapsed(time - now))" }
    let formatter = DateFormatter()
    formatter.dateFormat = "EEE HH:mm"
    return "resets " + formatter.string(from: Date(timeIntervalSince1970: time))
}

/// A window whose reset has passed says nothing about now.
func current(_ window: LimitWindow?, now: Double) -> LimitWindow? {
    guard let window, (window.resetsAt ?? .infinity) > now else { return nil }
    return window
}

/// The header's limits: Claude Code's five-hour and weekly use, in one chip.
struct LimitsChip: View {
    var limits: ToolLimits?
    var now: Double
    var controller: NotchController

    /// Dev only: a preview can show any weekly level (`CLAUDE_NOTCH_PREVIEW_WEEKLY=90`).
    static func displayed(_ limits: ToolLimits?) -> ToolLimits? {
        guard CommandLine.arguments.contains("--preview"),
              let text = ProcessInfo.processInfo.environment["CLAUDE_NOTCH_PREVIEW_WEEKLY"], let used = Double(text) else { return limits }
        return ToolLimits(fiveHour: limits?.fiveHour, weekly: LimitWindow(usedPercent: used, resetsAt: nil, minutes: 10080),
                          plan: limits?.plan, at: limits?.at ?? Date().timeIntervalSince1970, source: "preview")
    }

    var body: some View {
        let five = current(limits?.fiveHour, now: now), week = current(limits?.weekly, now: now)
        if five != nil || week != nil {
            let isOpen = controller.openPanel == "Usage"
            Button {
                withAnimation(Motion.slide) { controller.openPanel = isOpen ? nil : "Usage" }
            } label: {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) {
                        if let five { part("5h", five, isOpen: isOpen) }
                        if let week { part("wk", week, isOpen: isOpen) }
                    }
                    .lineLimit(1).fixedSize()
                    // Compact: the busier window's percent; the gauge keeps the tone colour.
                    HStack(spacing: 4) {
                        let top = max(five?.usedPercent ?? 0, week?.usedPercent ?? 0)
                        Image(systemName: "gauge.medium").font(Typo.caption(.semibold))
                            .foregroundStyle(isOpen ? Palette.onDone : top >= 70 ? limitColor(top) : Palette.ink3).decorative()
                        Text("\(Int(top.rounded()))%").font(Typo.label(.semibold).monospacedDigit())
                            .foregroundStyle(isOpen ? Palette.onDone : top >= 70 ? limitColor(top) : Palette.ink2)
                    }
                    .lineLimit(1).fixedSize()
                }
                .padding(.horizontal, 7).padding(.vertical, 2)
                .background(Capsule().fill(isOpen ? Palette.done : Palette.chip))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help(tooltip(five: five, week: week) + " · opens Usage")
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Usage limits")
            .accessibilityValue(tooltip(five: five, week: week))
            .accessibilityAddTraits(.isButton)
        }
    }

    private func part(_ label: String, _ window: LimitWindow, isOpen: Bool) -> some View {
        HStack(spacing: 3) {
            Text(label).font(Typo.label(.medium)).foregroundStyle(isOpen ? Palette.onDone : Palette.ink3)
            Text("\(Int(window.usedPercent.rounded()))%").font(Typo.label(.semibold).monospacedDigit())
                .foregroundStyle(isOpen ? Palette.onDone : window.usedPercent >= 70 ? limitColor(window.usedPercent) : Palette.ink2)
        }
    }

    private func tooltip(five: LimitWindow?, week: LimitWindow?) -> String {
        var parts = ["Claude Code plan limits"]
        if let five { parts.append("5 hours: \(Int(five.usedPercent.rounded()))%, \(resetText(five.resetsAt, now: now))") }
        if let week { parts.append("week: \(Int(week.usedPercent.rounded()))%, \(resetText(week.resetsAt, now: now))") }
        if let limits { parts.append("as of \(elapsed(now - limits.at)) ago") }
        return parts.joined(separator: " · ")
    }
}

/// The Usage panel's limits: each tool's windows with a bar, the use and the reset.
struct LimitsBlock: View {
    var claude: ToolLimits?
    var codex: ToolLimits?
    var now: Double

    var body: some View {
        let rows = self.rows
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text("Limits").font(Typo.caption(.semibold)).foregroundStyle(Palette.ink3)
                    InfoMark(text: "Claude Code: from the status line in a terminal, else asked of Claude Code itself (as its /usage does) every few minutes while it is in use. Codex: its newest session log. A window past its reset shows nothing until a new reading.")
                    Spacer()
                }
                ForEach(rows.indices, id: \.self) { index in
                    let row = rows[index]
                    HStack(spacing: 8) {
                        Text(row.tool).font(Typo.body(row.tool.isEmpty ? .regular : .medium)).foregroundStyle(Palette.ink.opacity(0.85))
                            .lineLimit(1).frame(width: 78, alignment: .leading)
                        Text(row.name).font(Typo.label()).foregroundStyle(Palette.ink3).frame(width: 46, alignment: .leading)
                        GeometryReader { proxy in
                            Capsule().fill(Palette.track).overlay(alignment: .leading) {
                                Capsule().fill(limitColor(row.window.usedPercent))
                                    .frame(width: max(3, proxy.size.width * min(1, row.window.usedPercent / 100)))
                            }
                        }
                        .frame(height: 6)
                        Text("\(Int(row.window.usedPercent.rounded()))%").font(Typo.label(.semibold).monospacedDigit())
                            .foregroundStyle(limitColor(row.window.usedPercent)).frame(width: 34, alignment: .trailing)
                        Text(row.note).font(Typo.label().monospacedDigit()).foregroundStyle(Palette.ink3)
                            .lineLimit(1).frame(width: 118, alignment: .leading)
                    }
                }
            }
        }
    }

    private struct Row { var tool: String; var name: String; var window: LimitWindow; var note: String }

    private var rows: [Row] {
        var rows: [Row] = []
        func add(_ tool: String, _ limits: ToolLimits?) {
            guard let limits else { return }
            let windows = [("5 hours", current(limits.fiveHour, now: now)), ("Week", current(limits.weekly, now: now))].filter { $0.1 != nil }
            // Readings older than a day are labelled with their age.
            let age = now - limits.at
            let stale = age > 86_400 ? " · \(age > 172_800 ? "\(Int(age / 86_400))d" : "\(Int(age / 3600))h") old" : ""
            let plan = limits.plan.map { " \($0.capitalized)" } ?? ""
            for (index, (name, window)) in windows.enumerated() {
                rows.append(Row(tool: index == 0 ? tool + plan : "", name: name, window: window!, note: resetText(window!.resetsAt, now: now) + stale))
            }
        }
        add("Claude", claude)
        add("Codex", codex)
        return rows
    }
}

/// Option buttons laid out in rows that wrap.
struct FlowOptions<Item: View>: View {
    var options: [String]
    @ViewBuilder var item: (String) -> Item

    var body: some View {
        FlowLayout(spacing: 6) {
            ForEach(options, id: \.self) { item($0) }
        }
    }
}

struct FlowLayout: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews)
        return CGSize(width: proposal.width ?? rows.map(\.width).max() ?? 0, height: rows.last.map { $0.y + $0.height } ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for row in arrange(width: bounds.width, subviews) {
            for (index, x) in zip(row.items, row.xs) {
                subviews[index].place(at: CGPoint(x: bounds.minX + x, y: bounds.minY + row.y), proposal: .unspecified)
            }
        }
    }

    private struct Row { var items: [Int] = []; var xs: [CGFloat] = []; var y: CGFloat = 0; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(width: CGFloat, _ subviews: Subviews) -> [Row] {
        var rows = [Row()]
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            if !rows[rows.count - 1].items.isEmpty, rows[rows.count - 1].width + spacing + size.width > width {
                let last = rows[rows.count - 1]
                rows.append(Row(y: last.y + last.height + spacing))
            }
            var row = rows[rows.count - 1]
            let x = row.items.isEmpty ? 0 : row.width + spacing
            row.items.append(index)
            row.xs.append(x)
            row.width = x + size.width
            row.height = max(row.height, size.height)
            rows[rows.count - 1] = row
        }
        return rows
    }
}

/// A small ⓘ whose explanation shows on hover, so the panels (and the setup window) carry no
/// paragraphs.
struct InfoMark: View {
    var text: String

    var body: some View {
        Image(systemName: "info.circle").font(Typo.label()).foregroundStyle(Palette.ink3).help(text)
            .accessibilityLabel("More information").accessibilityValue(text)
    }
}

/// Who is doing the work: Claude's mark for a Claude Code session, Cursor's for Cursor's own
/// agent, a mark in the agent's colour for the others; the app it runs in rides as a small badge
/// on the corner when that is another app.
struct AgentIcon: View {
    var session: SessionState
    var host: NSImage?
    @Environment(\.notchGlass) private var glass

    var body: some View {
        let kind = session.kind
        ZStack(alignment: .bottomTrailing) {
            Group {
                if session.isCursorAgent, let host {
                    Image(nsImage: host).resizable()
                } else if kind == .claude || kind == .cursor, let claude = AppInfo.of("com.anthropic.claudefordesktop")?.icon {
                    Image(nsImage: claude).resizable()
                } else if kind == .claude || kind == .cursor {
                    RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Palette.claude)
                        .overlay(Image(systemName: "asterisk").font(Typo.subtitle(.bold)).foregroundStyle(.white))
                } else {
                    RoundedRectangle(cornerRadius: 6, style: .continuous).fill(EngineTag.colors(kind).hue)
                        .overlay(Image(systemName: EngineTag.symbol(kind)).font(Typo.body(.bold)).foregroundStyle(.white))
                }
            }
            .frame(width: 24, height: 24)

            if !session.isCursorAgent {
                Group {
                    if let host {
                        Image(nsImage: host).resizable()
                    } else {
                        Image(systemName: "terminal.fill").resizable().scaledToFit().padding(2).foregroundStyle(.white)
                            .background(RoundedRectangle(cornerRadius: 3).fill(Color.gray))
                    }
                }
                .frame(width: 12, height: 12)
                .background(Circle().fill(glass.color(session.phase == .waiting ? Palette.badgeRingWaiting : Palette.badgeRing)).frame(width: 15, height: 15))
                .offset(x: 4, y: 4)
            }
        }
        .frame(width: 26, height: 26)
    }
}

/// The agent's name in its colour: "Claude Code", "Cursor Agent", "Codex", "Gemini CLI", or the
/// name of one the process watcher saw or that reported itself.
struct EngineTag: View {
    var kind: AgentKind

    var body: some View {
        let colors = Self.colors(kind)
        Text(kind.name)
            .font(Typo.label(.semibold)).foregroundStyle(colors.ink)
            .padding(.horizontal, 6).padding(.vertical, 1)
            .background(Capsule().fill(colors.hue.opacity(0.16)))
            .lineLimit(1)
            .fixedSize()
    }

    /// The text colour and the hue behind it.
    static func colors(_ kind: AgentKind) -> (ink: Color, hue: Color) {
        switch kind {
        case .claude: return (Palette.claude, Palette.claudeHue)
        case .cursor: return (Palette.mcp, Palette.mcpHue)
        case .codex: return (Palette.done, Palette.doneHue)
        case .gemini: return (Palette.bitbucket, Palette.bitbucketHue)
        case .other: return (Palette.ink2, Color.gray)
        }
    }

    /// The mark for an agent without an app icon of its own.
    static func symbol(_ kind: AgentKind) -> String {
        switch kind {
        case .codex: return "chevron.left.forwardslash.chevron.right"
        case .gemini: return "sparkles"
        default: return "cpu"
        }
    }
}

/// The line along a working row's bottom edge: a hairline, filled in the text's own grey.
struct TurnProgress: View {
    var fraction: Double

    var body: some View {
        GeometryReader { proxy in
            Capsule().fill(Palette.ink3.opacity(0.6))
                .frame(width: max(4, proxy.size.width * fraction))
        }
        .frame(height: 1.5)
        .animation(Motion.reduce ? nil : .linear(duration: 1), value: fraction)
        .allowsHitTesting(false)
    }
}

/// A row's card: the fill and the hairline edge every row in the list shares.
struct RowCard: ViewModifier {
    var tint: Color = Palette.card
    var edge: Color = Palette.hairline
    var padding: CGFloat = 10
    @Environment(\.notchGlass) private var glass

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(glass.color(tint)))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(glass.color(edge), lineWidth: 1))
    }
}

extension View {
    func rowCard(tint: Color = Palette.card, edge: Color = Palette.hairline, padding: CGFloat = 10) -> some View {
        modifier(RowCard(tint: tint, edge: edge, padding: padding))
    }
}

/// A row that lifts a little under the pointer and dips while pressed.
struct RowButtonStyle: ButtonStyle {
    /// A name for the row's hover zone, when something around the row needs to know the same hover.
    var hoverKey: String? = nil

    func makeBody(configuration: Configuration) -> some View {
        RowBody(label: configuration.label, isPressed: configuration.isPressed, keyOverride: hoverKey)
    }
}

/// In the notch the hover comes from the controller's pointer tick (HoverHub): onHover never fires
/// in its panel, which is never key. Elsewhere, onHover.
struct RowBody<Label: View>: View {
    var label: Label
    var isPressed: Bool
    var keyOverride: String? = nil
    @Environment(\.hoverHub) private var hub
    @State private var ownKey = "row-" + UUID().uuidString
    private var key: String { keyOverride ?? ownKey }
    @State private var isHovered = false

    var body: some View {
        if let hub {
            HoverZone(hub: hub, key: key) { styled($0) }
        } else {
            styled(isHovered).onHover { isHovered = $0 }
        }
    }

    private func styled(_ hovered: Bool) -> some View {
        label
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.cardHover).opacity(hovered && !isPressed ? 1 : 0).allowsHitTesting(false))
            .brightness(isPressed ? -0.04 : 0)
            .scaleEffect(isPressed ? 0.985 : 1)
            .animation(Motion.ease(0.12), value: isPressed)
            .animation(Motion.ease(0.12), value: hovered)
    }
}

/// Calls `onCell` when the pointer moves onto another cell of `grid`.
struct GridHoverReader: View {
    @ObservedObject var hub: HoverHub
    let grid: String
    var onCell: (HoverHub.Cell) -> Void

    var body: some View {
        Color.clear
            .onChange(of: hub.cell) { _, cell in
                if let cell, cell.grid == grid { onCell(cell) }
            }
    }
}

/// Prod after a session's push or deploy.
struct ProdWatch: Equatable {
    var level: ProdStore.Level
    var since: Double
    var what: String
    var alerting: String?
}

struct ProdWatchLine: View {
    var watch: ProdWatch
    var now: Double

    var body: some View {
        let (color, state): (Color, String) = {
            switch watch.level {
            case .unknown: return (Palette.ink3, "no answer yet")
            case .ok: return (Palette.done, "all OK")
            case .warn: return (Palette.waiting, "warning")
            case .alert: return (Palette.failed, watch.alerting.map { "alerting: \($0)" } ?? "alerting")
            }
        }()
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text("Prod \(elapsed(now - watch.since)) after \(watch.what): \(state)")
                .font(Typo.label()).foregroundStyle(watch.level >= .warn ? color : Palette.ink2)
                .lineLimit(1).truncationMode(.tail)
        }
        .help("For 20 minutes after this session ran \(watch.what), its row shows the Prod chip's state: your Datadog monitors, incidents and numbers. It does not know which service the push went to.")
    }
}

/// Stop, Pause or Resume, and Note, beside a row's Details button: open details show them, and a
/// paused or stopping row keeps them. A watched agent's Stop quits it, so it takes a second click.
struct RowControls: View {
    @ObservedObject var controls: AgentControls
    var session: SessionState
    var title: String
    @State private var confirmQuit = false

    var body: some View {
        let kind = AgentControls.kind(of: session)
        if kind != .none, session.phase != .idle || controls.isPaused(session) {
            HStack(spacing: 4) {
                if controls.troubled.contains(session.id) {
                    Text(AgentControls.troubleText).font(Typo.label(.medium)).foregroundStyle(Palette.failed)
                        .lineLimit(1).fixedSize()
                }
                if kind == .hooked {
                    icon("text.bubble", help: controls.hasNote(session) ? "A note waits for its next step; click to change it" : "Send Claude a note with its next step") {
                        controls.askNote(session, title: title)
                    }
                    .opacity(controls.hasNote(session) ? 1 : 0.85)
                }
                icon(controls.isPaused(session) ? "play.fill" : "pause.fill",
                     help: controls.isPaused(session) ? "Resume"
                        : kind == .hooked ? "Pause: its next step waits until you resume (up to 30 minutes)"
                        : "Pause its processes (a reply it is streaming may time out)") {
                    controls.togglePause(session)
                }
                if !controls.isStopping(session) {
                    icon("stop.fill", tint: Palette.failed,
                         help: kind == .hooked ? "Stop before its next step" : confirmQuit ? "Click again to quit it" : "Quit this agent") {
                        if kind == .process, !confirmQuit {
                            confirmQuit = true
                            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { confirmQuit = false }
                        } else {
                            controls.stop(session)
                        }
                    }
                    .overlay {
                        if confirmQuit { Capsule().strokeBorder(Palette.failed, lineWidth: 1) }
                    }
                }
            }
        }
    }

    private func icon(_ symbol: String, tint: Color = Palette.ink2, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(Typo.caption(.semibold)).foregroundStyle(tint)
                .frame(width: 22, height: 18)
                .background(Capsule().fill(Palette.chip))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(help)
        .ax(help)
    }
}

/// A few lines of what a call changes: removed lines tinted red, added ones green, a plan's plain.
struct PreviewLines: View {
    var lines: [ApprovalRequest.PreviewLine]

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(mark(line.kind)).foregroundStyle(color(line.kind)).frame(width: 7, alignment: .leading)
                    Text(line.text.isEmpty ? " " : line.text).foregroundStyle(Palette.ink.opacity(0.8))
                        .lineLimit(1).truncationMode(.tail)
                }
                .font(Typo.label(mono: true))
                .padding(.horizontal, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(background(line.kind))
            }
        }
        .padding(.vertical, 4).padding(.horizontal, 3)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Palette.inset))
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }

    private func mark(_ kind: ApprovalRequest.PreviewLine.Kind) -> String {
        switch kind { case .removed: return "−"; case .added: return "+"; case .context: return "" }
    }
    private func color(_ kind: ApprovalRequest.PreviewLine.Kind) -> Color {
        switch kind { case .removed: return Palette.failed; case .added: return Palette.done; case .context: return Palette.ink3 }
    }
    private func background(_ kind: ApprovalRequest.PreviewLine.Kind) -> Color {
        switch kind {
        case .removed: return Palette.failedHue.opacity(0.10)
        case .added: return Palette.doneHue.opacity(0.10)
        case .context: return .clear
        }
    }
}

struct SessionRow: View {
    var session: SessionState
    /// The chat's name, as its editor lists it.
    var title: String
    var now: Double
    var agentActivity: [String: Double]
    var agentModels: [String: String] = [:]
    /// This session's tokens and cost, its subagents' included, and their share of it.
    var usage: TokenTally?
    var agentUsage: TokenTally?
    var isDetailed = false
    /// Room kept at the bottom for an approval card laid over the row.
    var reserved: CGFloat = 0
    /// Its recent spend and prompt cache.
    var live: LiveSpend?
    /// Setup's Compact rows: the project line goes, its tags move up beside the title.
    var compact = false
    /// Prod while it settles after this session's push or deploy.
    var prodWatch: ProdWatch?
    /// The pull request's line is laid over the row's bottom left (so the last line leaves room).
    var hasPRLine = false
    /// The session folder's git state, and the latest CI run on its branch.
    var git: SessionGit?
    var ci: CIMark?
    /// Where the session works when that is another checkout (a linked worktree) than its start
    /// folder; `git` is then that folder's. And the subagents working in other worktrees, by id.
    var work: SessionWork?
    var agentWork: [String: SessionWork] = [:]
    /// Paused or being stopped from the notch.
    var paused = false
    var stopping = false
    /// The Details button's width and gap, kept free at the end of the row's last line.
    static let cornerRoom: CGFloat = 70
    /// A compact row's least content height (its padding, 7 a side, comes on top).
    static let compactContentMin: CGFloat = 44
    /// What a compact row keeps free under its last line for the Details button (its padding is 3 less).
    static let compactCornerRoom: CGFloat = 22

    var body: some View {
        let app = AppInfo.of(session.appBundleId)
        HStack(alignment: .top, spacing: 10) {
            AgentIcon(session: session, host: app?.icon)

            VStack(alignment: .leading, spacing: 4) {
                // The chat's name, as its editor lists it.
                HStack(spacing: 6) {
                    Text(title).font(compact ? Typo.subtitle(.semibold) : Typo.title(.semibold)).foregroundStyle(Palette.ink)
                        .lineLimit(1).truncationMode(.tail)
                        .help(title)
                    if compact { EngineTag(kind: session.kind) }
                    Spacer(minLength: 4)
                    StatusChip(session: session, now: now).fixedSize()
                        .help("This turn: time since your last message")
                }
                // Under it: the project, who runs it and where, and on what model.
                if !compact {
                HStack(spacing: 6) {
                    if title != session.project {
                        Text(session.project).font(Typo.label(.semibold)).foregroundStyle(Palette.ink2).lineLimit(1)
                    }
                    EngineTag(kind: session.kind)
                    if !session.isCursorAgent {
                        Text(app.map { "in \($0.name)" } ?? "in Terminal").font(Typo.label()).foregroundStyle(Palette.ink3).lineLimit(1)
                    }
                    if let model = session.model {
                        Text(modelName(model)).font(Typo.label(.medium)).foregroundStyle(Palette.ink.opacity(0.75))
                            .padding(.horizontal, 6).padding(.vertical, 1)
                            .background(Capsule().fill(Palette.chip))
                            .lineLimit(1).fixedSize()
                    }
                    pace
                }
                }
                // With nothing under it, the last line leaves room on its right for the Details
                // button instead of a line of its own.
                let inline = reserved == 0 && !isDetailed && session.agents.isEmpty && openTodos == nil && !paused && !stopping && prodWatch == nil && !hasPRLine
                let mcpLine = !isDetailed && !compact && !session.mcp.isEmpty
                let metaLine = !compact && hasMeta
                activity.padding(.trailing, inline && !mcpLine && !metaLine ? Self.cornerRoom : 0)
                if metaLine {
                    SessionMetaLine(session: session, git: git, ci: ci, work: work, otherTrees: otherTrees, now: now)
                        .padding(.trailing, inline && !mcpLine ? Self.cornerRoom : 0)
                }
                if let todos = openTodos { todoLine(todos) }
                if let prodWatch { ProdWatchLine(watch: prodWatch, now: now) }
                if !session.agents.isEmpty { agents }
                if isDetailed {
                    details
                } else if mcpLine {
                    Text("MCP  " + top(session.mcp, 3))
                        .font(Typo.label()).foregroundStyle(Palette.ink3).lineLimit(1)
                        .padding(.trailing, inline ? Self.cornerRoom : 0)
                }
                // Room for the Details button in the corner, and the approval card above it.
                if !inline { Color.clear.frame(height: (compact ? Self.compactCornerRoom : 14) + reserved) }
            }
        }
        // Compact rows: tall enough for the status chip and the Details button under it with a gap
        // (the one-line rows were exactly their sum, so they touched or overlapped while settling),
        // and the same in every state, so the list does not jump when a row changes state.
        .frame(minHeight: compact ? Self.compactContentMin : nil, alignment: .top)
        .rowCard(tint: session.phase == .waiting ? Palette.waitingTint : session.isFailed ? Palette.failedTint : Palette.card,
                 edge: session.phase == .waiting ? Palette.waitingEdge : session.isFailed ? Palette.failedEdge : Palette.hairline,
                 padding: compact ? 7 : 10)
        // While it works, a quiet line along the bottom, timed by its last turn.
        .overlay(alignment: .bottom) {
            if session.phase == .working, let started = session.turnStartedAt {
                TurnProgress(fraction: Self.progress(now - started, last: session.lastTurnSeconds))
                    .padding(.horizontal, 14).padding(.bottom, 1.5)
                    .transition(.opacity)
            }
        }
        .animation(Motion.easeInOut(0.3), value: session.phase)
    }

    /// Worktrees running subagents work in, besides the one the row shows.
    private var otherTrees: Int { Set(agentWork.values.filter { $0.dir != work?.dir }.map(\.dir)).count }

    /// Something to show on the line under the activity: the branch, a CI mark, the context.
    private var hasMeta: Bool {
        (git.flatMap(GitMarks.branchText) != nil) || ci != nil || session.contextPercent != nil
    }

    /// How far along this turn looks, against the last turn's length (a minute when none):
    /// slowing as it nears the end, and never quite there while it runs.
    static func progress(_ elapsed: Double, last: Double?) -> Double {
        let expected = max(last ?? 60, 15)
        return min(0.97, 1 - exp(-elapsed / expected))
    }

    /// While it works, what it spends a minute; while idle, how long its prompt cache stays warm.
    @ViewBuilder private var pace: some View {
        if session.phase != .idle, let rate = live?.perMinute(now: now, since: session.turnStartedAt) {
            Text("\(money(rate))/min").font(Typo.label(.medium).monospacedDigit()).foregroundStyle(Palette.ink3)
                .lineLimit(1).fixedSize()
                .help("This session's replies, subagents included, over the last 10 minutes (or this turn, if shorter), at API prices.")
        } else if session.phase == .idle, let cold = session.promptCacheExpiresAt ?? live?.coldAt, cold > now {
            Text("cache \(cold - now >= 60 ? "\(Int(((cold - now) / 60).rounded(.up)))m" : "\(Int(cold - now))s")").font(Typo.label(.medium).monospacedDigit())
                .foregroundStyle(cold - now < 300 ? Palette.waiting : Palette.ink3)
                .lineLimit(1).fixedSize()
                .help("The prompt cache stays warm \(elapsed(cold - now)) more, renewed by each reply. A prompt after that re-reads the whole context at the full input price.")
        }
    }

    @ViewBuilder private var activity: some View {
        if stopping {
            Label("Stopping before its next step", systemImage: "stop.fill")
                .font(Typo.body(.medium)).foregroundStyle(Palette.failed).lineLimit(1)
        } else if paused {
            Label(session.id.hasPrefix("watch-") ? "Paused" : "Paused: its next step waits for you", systemImage: "pause.fill")
                .font(Typo.body(.medium)).foregroundStyle(Palette.waiting).lineLimit(1)
        } else if session.isCompacting(at: now) {
            // Claude is summarising the conversation to free its context (PreCompact until PostCompact).
            HStack(spacing: 6) {
                Spinner(size: 9)
                Text("Compacting context…").font(Typo.body(.medium)).foregroundStyle(Palette.claude).lineLimit(1)
            }
        } else {
            phaseActivity
        }
    }

    @ViewBuilder private var phaseActivity: some View {
        switch session.phase {
        case .waiting:
            Label("Waiting for \(session.waitingFor ?? "you")", systemImage: "hand.raised.fill")
                .font(Typo.body(.medium)).foregroundStyle(Palette.waiting).lineLimit(1)
        case .working:
            if let tool = session.current {
                ToolLine(tool: tool, now: now)
            } else if let last = session.lastTool {
                Text("last ▸ \(label(last)) · \(elapsed(now - last.since)) ago")
                    .font(Typo.body()).foregroundStyle(Palette.ink2).lineLimit(1)
            } else {
                Text("Thinking…").font(Typo.body()).foregroundStyle(Palette.ink2)
            }
        case .idle:
            if session.isFailed {
                Label(session.failureText + (session.failedAt.map { " · \(elapsed(now - $0)) ago" } ?? ""), systemImage: "exclamationmark.octagon.fill")
                    .font(Typo.body(.medium)).foregroundStyle(Palette.failed).lineLimit(1)
            } else {
                Text(idleText).font(Typo.body()).foregroundStyle(Palette.ink3).lineLimit(1)
            }
        }
    }

    private var idleText: String {
        var parts: [String] = []
        if let done = session.finishedAt { parts.append("Done \(elapsed(now - done)) ago") } else { parts.append("Idle") }
        if let took = session.lastTurnSeconds { parts.append("took \(elapsed(took))") }
        if session.backgroundTasks > 0 { parts.append("\(session.backgroundTasks) in background") }
        return parts.joined(separator: " · ")
    }

    /// Claude's to-do list while some of it is left.
    private var openTodos: [TodoItem]? {
        guard let todos = session.todos, !todos.isEmpty, todos.contains(where: { $0.status != .completed }) else { return nil }
        return todos
    }

    /// How far down the to-do list it is, and the item under way.
    private func todoLine(_ todos: [TodoItem]) -> some View {
        let done = todos.filter { $0.status == .completed }.count
        let current = todos.first { $0.status == .inProgress }
        return HStack(spacing: 6) {
            Image(systemName: "checklist").font(Typo.caption(.semibold)).foregroundStyle(Palette.ink3).accessibilityLabel("To-do list")
            Text("\(done)/\(todos.count)").font(Typo.label(.semibold).monospacedDigit()).foregroundStyle(Palette.ink2)
            if let current {
                Text(current.activeForm ?? current.content).font(Typo.label()).foregroundStyle(Palette.ink2)
                    .lineLimit(1).truncationMode(.tail)
            }
        }
        .help(todos.map { "\($0.status == .completed ? "✓" : $0.status == .inProgress ? "▸" : "·") \($0.content)" }.joined(separator: "\n"))
    }

    /// Running subagents first, then the ones that ended in the last few minutes.
    private var agents: some View {
        let ordered = session.runningAgents + session.agents.filter { !$0.isRunning }.sorted { ($0.endedAt ?? 0) > ($1.endedAt ?? 0) }
        let shown = ordered.prefix(isDetailed ? 12 : 4)
        return VStack(alignment: .leading, spacing: 5) {
            ForEach(Array(shown), id: \.id) { agent in
                AgentLine(agent: agent, now: now, lastActivity: agentActivity[agent.id], model: agentModels[agent.id] ?? agent.model,
                          work: agentWork[agent.id])
            }
            if ordered.count > shown.count {
                Text("+\(ordered.count - shown.count) more agents").font(Typo.label()).foregroundStyle(Palette.ink3)
            }
        }
        .padding(.top, 2)
    }

    private func top(_ counts: [String: Int], _ limit: Int) -> String {
        counts.sorted { $0.value > $1.value }.prefix(limit).map { "\($0.key) \($0.value)" }.joined(separator: " · ")
    }

    private func label(_ tool: ToolNow) -> String {
        tool.server.map { "\($0) · \(tool.shortName)" } ?? tool.name
    }

    /// Everything else the session's state knows, as label and value rows.
    private var details: some View {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var rows: [(String, String)] = [
            ("Folder", session.cwd.replacingOccurrences(of: home, with: "~")),
            ("Runs in", session.isCursorAgent ? "Cursor's own agent"
                : "\(session.kind.name) · \(AppInfo.of(session.appBundleId)?.name ?? (session.kind == .claude ? session.entrypoint : nil) ?? "terminal")"),
            ("Model", session.model.map { "\(modelName($0)) · \($0)" } ?? "—"),
            ("Session", "started \(elapsed(now - session.startedAt)) ago · \(session.toolCount) tool calls"),
        ]
        if session.phase == .working, let turn = session.turnStartedAt {
            rows.append(("This turn", "running \(elapsed(now - turn))"))
        }
        if let usage, !usage.isEmpty {
            rows.append(("Tokens", "\(compactTokens(usage.total)) · in \(compactTokens(usage.input)) · out \(compactTokens(usage.output)) · cache write \(compactTokens(usage.cacheWrite)) · cache read \(compactTokens(usage.cacheRead))"))
            var cost = "≈\(money(usage.cost))"
            if let agentUsage, !agentUsage.isEmpty { cost += " · subagents \(money(agentUsage.cost))" }
            rows.append(("Cost", cost))
        } else if session.isCursorAgent {
            rows.append(("Tokens", "not reported by Cursor"))
        }
        if session.isFailed {
            rows.append(("Failed", "\(session.failureText) (\(session.failure ?? "unknown"))" + (session.failedAt.map { " · \(elapsed(now - $0)) ago" } ?? "") + ". Ends with your next message."))
        }
        if let line = ContextText.detail(session) { rows.append(("Context", line)) }
        if session.isCompacting(at: now), let since = session.compactingSince { rows.append(("Compacting", "for \(elapsed(now - since))")) }
        if let git, let line = GitMarks.fullLine(git) { rows.append(("Git", line)) }
        if let work { rows.append(("Worktree", work.line)) }
        if otherTrees > 0 { rows.append(("Subagent trees", agentWork.values.filter { $0.dir != work?.dir }.map { "\(GitMarks.branchText($0.git) ?? "?") (\($0.name))" }.sorted().joined(separator: " · "))) }
        if let ci { rows.append(("CI", "\(ci.name) · \(ci.word) · \(elapsed(now - ci.at)) ago")) }
        if let took = session.lastTurnSeconds { rows.append(("Last turn", "took \(elapsed(took))")) }
        if let last = session.lastTool { rows.append(("Last tool", "\(label(last)) · \(elapsed(now - last.since)) ago")) }
        let finished = session.agents.filter { !$0.isRunning }
        if !session.agents.isEmpty {
            rows.append(("Agents", "\(session.runningAgents.count) running · \(finished.filter { $0.outcome == .done }.count) done · \(finished.filter { $0.outcome == .failed }.count) failed · \(finished.filter { $0.outcome == .stopped }.count) stopped"))
        }
        if !session.mcp.isEmpty { rows.append(("MCP", top(session.mcp, 12))) }
        if session.backgroundTasks > 0 { rows.append(("Background", "\(session.backgroundTasks) tasks running")) }
        if let todos = session.todos, !todos.isEmpty {
            rows.append(("To-dos", todos.map { "\($0.status == .completed ? "✓" : $0.status == .inProgress ? "▸" : "·") \($0.content)" }.joined(separator: "\n")))
        }
        return VStack(alignment: .leading, spacing: 3) {
            ForEach(rows, id: \.0) { row in
                HStack(alignment: .top, spacing: 8) {
                    Text(row.0).font(Typo.label(.semibold)).foregroundStyle(Palette.ink3).frame(width: 62, alignment: .leading)
                    Text(row.1).font(Typo.label()).foregroundStyle(Palette.ink2).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.inset))
        .padding(.top, 2)
    }
}

/// What the context numbers say, in words.
enum ContextText {
    static func tokens(_ n: Int) -> String { n >= 1_000_000 ? String(format: "%.1fM", Double(n) / 1e6) : n >= 1000 ? "\(Int((Double(n) / 1000).rounded()))K" : "\(n)" }

    /// "124K of 1M tokens · 12% · Claude compacts at about 967K".
    static func detail(_ session: SessionState) -> String? {
        guard let used = session.contextTokens, let window = session.contextWindow, let percent = session.contextPercent else { return nil }
        let point = ContextUse.compactPoint(window: window, env: session.autoCompact)
        var text = "\(tokens(used)) of \(tokens(window)) tokens · \(percent)% · Claude compacts at about \(tokens(point))"
        switch session.contextLevel {
        case .normal: break
        case .warn: text += " · getting full"
        case .strong: text += " · almost full"
        }
        return text
    }
}

/// A thin bar and percent for the context window, amber from 80% and red from 92% of the point
/// Claude compacts at.
struct ContextMeter: View {
    var session: SessionState

    var body: some View {
        if let percent = session.contextPercent {
            let level = session.contextLevel
            let color: Color = level == .strong ? Palette.failed : level == .warn ? Palette.waiting : Palette.ink2
            HStack(spacing: 5) {
                ZStack(alignment: .leading) {
                    Capsule().fill(Palette.track)
                    Capsule().fill(color).frame(width: max(Self.width * CGFloat(min(percent, 100)) / 100, percent > 0 ? 4 : 0))
                }
                .frame(width: Self.width, height: 4)
                Text("\(percent)%").font(Typo.label(.medium).monospacedDigit()).foregroundStyle(level == .normal ? Palette.ink3 : color)
            }
            .fixedSize()
            .help(ContextText.detail(session).map { "Context window: \($0)" } ?? "Context window")
            .ax("Context window", value: "\(percent) percent used" + (level == .strong ? ", almost full" : level == .warn ? ", getting full" : ""))
        }
    }

    static let width: CGFloat = 34
}

/// The line under a row's activity: the git branch with its marks, the latest CI run on it, and
/// the context window. The branch gives way first (middle-truncated); the rest keeps its size.
struct SessionMetaLine: View {
    var session: SessionState
    var git: SessionGit?
    var ci: CIMark?
    var work: SessionWork?
    /// Other worktrees running subagents work in.
    var otherTrees = 0
    var now: Double

    var body: some View {
        HStack(spacing: 8) {
            if let git, let branch = GitMarks.branchText(git) {
                HStack(spacing: 5) {
                    Image(systemName: "arrow.triangle.branch").font(Typo.caption(.semibold)).foregroundStyle(Palette.ink3).decorative()
                    Text(branch).font(Typo.label(.medium)).foregroundStyle(Palette.ink2)
                        .lineLimit(1).truncationMode(.middle)
                        .layoutPriority(-1)
                    let marks = GitMarks.marks(git)
                    if !marks.isEmpty {
                        Text(marks.joined(separator: " ")).font(Typo.label(.medium).monospacedDigit())
                            .foregroundStyle(git.changed > 0 || git.ahead > 0 ? Palette.waiting : Palette.ink3)
                            .lineLimit(1).fixedSize()
                    }
                    if let work {
                        HStack(spacing: 3) {
                            Image(systemName: "square.stack.3d.up").font(Typo.caption(.semibold)).foregroundStyle(Palette.ink3).decorative()
                            Text(work.name).font(Typo.label()).foregroundStyle(Palette.ink3).lineLimit(1).truncationMode(.middle)
                        }
                        .layoutPriority(-2)
                    }
                    if otherTrees > 0 {
                        Text("+\(otherTrees) worktree\(otherTrees == 1 ? "" : "s")").font(Typo.label()).foregroundStyle(Palette.ink3)
                            .lineLimit(1).fixedSize()
                    }
                }
                .help([work?.line, GitMarks.fullLine(git) ?? branch].compactMap { $0 }.joined(separator: "\n"))
                .ax("Git", value: (work.map { "working in worktree \($0.name). " } ?? "") + (GitMarks.fullLine(git) ?? branch))
            }
            if let ci { CIButton(ci: ci, now: now) }
            Spacer(minLength: 0)
            ContextMeter(session: session)
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// The CI mark: running, passed or failed for the latest run on the branch; a click opens it.
struct CIButton: View {
    var ci: CIMark
    var now: Double

    var body: some View {
        let color: Color = ci.state == .failed ? Palette.failed : ci.state == .passed ? Palette.done : Palette.claude
        Button {
            SafeLink.open(ci.url, for: ci.source == .pipelines ? .bitbucket : .expo)
        } label: {
            HStack(spacing: 4) {
                switch ci.state {
                case .running: Spinner(size: 8)
                case .passed: Image(systemName: "checkmark.circle.fill").font(Typo.caption(.semibold)).foregroundStyle(color).decorative()
                case .failed: Image(systemName: "xmark.circle.fill").font(Typo.caption(.semibold)).foregroundStyle(color).decorative()
                }
                Text(ci.word).font(Typo.label(.medium)).foregroundStyle(ci.state == .passed ? Palette.ink3 : color)
            }
            .fixedSize()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("\(ci.name) \(ci.word), \(elapsed(now - ci.at)) ago. Opens it.")
        .ax("CI", value: "\(ci.name) \(ci.word)", hint: "Opens the run")
    }
}

/// One subagent: what it is doing or how it ended, with its own clock that stops when it does.
struct AgentLine: View {
    var agent: AgentNow
    var now: Double
    var lastActivity: Double?
    var model: String?
    /// Its own worktree, when it works in another one than the session's.
    var work: SessionWork?
    /// A running agent that has not written for this long is flagged as quiet.
    private let quietAfter: Double = 90

    var body: some View {
        HStack(alignment: .top, spacing: 7) {
            icon.frame(width: 12, height: 12).padding(.top, 2)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(agent.type).font(Typo.body(.semibold)).foregroundStyle(Palette.ink.opacity(agent.isRunning ? 0.92 : 0.6))
                    if let description = agent.description {
                        Text(description).font(Typo.body()).foregroundStyle(Palette.ink2).lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    Text(elapsed((agent.endedAt ?? now) - agent.startedAt))
                        .font(Typo.label(.medium).monospacedDigit())
                        .foregroundStyle(agent.isRunning ? Palette.claude : Palette.ink3)
                }
                Text(detail).font(Typo.label()).foregroundStyle(detailColor).lineLimit(1)
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.subcard.opacity(agent.isRunning ? 1 : 0.5)))
    }

    @ViewBuilder private var icon: some View {
        switch agent.outcome {
        case nil: Spinner(size: 10)
        case .done: Image(systemName: "checkmark.circle.fill").resizable().foregroundStyle(Palette.done).accessibilityLabel("Done")
        case .failed: Image(systemName: "xmark.circle.fill").resizable().foregroundStyle(Palette.failed).accessibilityLabel("Failed")
        case .stopped: Image(systemName: "stop.circle.fill").resizable().foregroundStyle(Palette.waiting).accessibilityLabel("Stopped")
        }
    }

    private var isQuiet: Bool {
        guard agent.isRunning, agent.current == nil, let lastActivity else { return false }
        return now - lastActivity > quietAfter
    }

    private var detail: String {
        var parts: [String] = []
        if let tool = agent.current {
            parts.append("▸ \(label(tool)) \(elapsed(now - tool.since))")
        } else if isQuiet, let lastActivity {
            parts.append("quiet for \(elapsed(now - lastActivity))")
        } else if agent.isRunning {
            parts.append("thinking…")
        } else {
            parts.append(agent.outcome == .failed ? "failed" : agent.outcome == .stopped ? "stopped" : "done")
        }
        parts.append(agent.toolCount == 1 ? "1 tool" : "\(agent.toolCount) tools")
        if !agent.mcp.isEmpty {
            parts.append(agent.mcp.sorted { $0.value > $1.value }.prefix(2).map { "\($0.key) \($0.value)" }.joined(separator: " "))
        }
        if agent.current == nil, let last = agent.lastTool { parts.append("last \(label(last))") }
        if let work, let branch = GitMarks.branchText(work.git) { parts.append("⎇ \(branch) (\(work.name))") }
        if let model { parts.append(modelName(model)) }
        if agent.isBackground == true { parts.append("background") }
        return parts.joined(separator: " · ")
    }

    private var detailColor: Color {
        if agent.outcome == .failed { return Palette.failed }
        if isQuiet { return Palette.waiting.opacity(0.9) }
        return Palette.ink3
    }

    private func label(_ tool: ToolNow) -> String {
        tool.server.map { "\($0) · \(tool.shortName)" } ?? tool.name
    }
}

struct ToolLine: View {
    var tool: ToolNow
    var now: Double

    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(tool.server == nil ? Palette.claude : Palette.mcp).frame(width: 6, height: 6)
            Text(tool.server.map { "\($0) · \(tool.shortName)" } ?? tool.name)
                .font(Typo.body(.medium)).foregroundStyle(Palette.ink.opacity(0.88)).lineLimit(1)
            Text(elapsed(now - tool.since)).font(Typo.body().monospacedDigit()).foregroundStyle(Palette.ink3)
        }
    }
}

/// A row's state at a glance: a session's phase, or a build's.
struct StatusChip: View {
    enum Kind: Equatable {
        case working(since: Double), waiting, idle
        case queued, running(since: Double), failed, passed, canceled
        /// Waiting at a manual step, or for a deployment lock; with how long when it is long.
        case paused(age: String?), held(age: String?)
    }

    var kind: Kind
    var now: Double

    init(kind: Kind, now: Double) {
        self.kind = kind
        self.now = now
    }

    init(session: SessionState, now: Double) {
        switch session.phase {
        case .working: kind = .working(since: session.turnStartedAt ?? session.updatedAt)
        case .waiting: kind = .waiting
        case .idle: kind = session.isFailed ? .failed : .idle
        }
        self.now = now
    }

    var body: some View {
        HStack(spacing: 5) {
            switch kind {
            case .working(let since), .running(let since):
                Spinner(size: 9)
                Text(elapsed(now - since))
                    .font(Typo.body(.semibold).monospacedDigit()).foregroundStyle(Palette.claude)
            case .waiting:
                Text("Needs you").font(Typo.body(.bold)).foregroundStyle(.black)
            case .idle:
                Image(systemName: "checkmark").font(Typo.caption(.bold)).foregroundStyle(Palette.done)
                Text("Idle").font(Typo.body(.medium)).foregroundStyle(Palette.ink2)
            case .queued:
                Image(systemName: "clock").font(Typo.caption(.semibold)).foregroundStyle(Palette.ink2)
                Text("Queued").font(Typo.body(.medium)).foregroundStyle(Palette.ink2)
            case .paused(let age), .held(let age):
                Image(systemName: kind == .paused(age: age) ? "pause.fill" : "lock.fill").font(Typo.micro(.bold)).foregroundStyle(Palette.waiting)
                Text((kind == .paused(age: age) ? "Paused" : "Waiting") + (age.map { " · \($0)" } ?? ""))
                    .font(Typo.body(.medium)).foregroundStyle(Palette.waiting)
            case .failed:
                Image(systemName: "xmark").font(Typo.caption(.bold)).foregroundStyle(Palette.failed)
                Text("Failed").font(Typo.body(.semibold)).foregroundStyle(Palette.failed)
            case .passed:
                Image(systemName: "checkmark").font(Typo.caption(.bold)).foregroundStyle(Palette.done)
                Text("Done").font(Typo.body(.medium)).foregroundStyle(Palette.ink2)
            case .canceled:
                Image(systemName: "stop.fill").font(Typo.micro(.bold)).foregroundStyle(Palette.ink3)
                Text("Canceled").font(Typo.body(.medium)).foregroundStyle(Palette.ink3)
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 3)
        .background(Capsule().fill(kind == .waiting ? Palette.waitingHue : kind == .failed ? Palette.failedHue.opacity(0.14) : Palette.chip))
        // A new state cross-fades in and the capsule eases to its new width.
        .animation(Motion.spring(0.3, 0.8), value: kind)
    }
}
