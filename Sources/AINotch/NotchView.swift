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

/// The same with a value of its own for each theme under Increase Contrast.
func adaptive(light: NSColor, dark: NSColor, strongLight: NSColor, strongDark: NSColor) -> Color {
    Color(nsColor: NSColor(name: nil) {
        switch $0.bestMatch(from: [.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua]) {
        case .darkAqua?: dark
        case .accessibilityHighContrastAqua?: strongLight
        case .accessibilityHighContrastDarkAqua?: strongDark
        default: light
        }
    })
}

func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: r, green: g, blue: b, alpha: a)
}

func gray(_ w: CGFloat, _ a: CGFloat = 1) -> NSColor { NSColor(white: w, alpha: a) }

/// The colours by role, each with a light and a dark value. The notch is dark in every theme: one graphite surface,
/// depth by a hairline and one step of lightness, and colour only for a state.
enum Palette {
    // The accent hues as they read on black. Tints behind tags use them in both themes.
    static let claudeHue = Color(red: 0.85, green: 0.47, blue: 0.34)
    /// Status, one set app-wide: queued (a grey ring), success, failed, waiting; running is `running`.
    static let queuedHue = Color(white: 0.62)
    static let waitingHue = Color(red: 0xF0 / 255, green: 0xB4 / 255, blue: 0x5C / 255)
    static let doneHue = Color(red: 0x5D / 255, green: 0xC9 / 255, blue: 0x8C / 255)
    static let failedHue = Color(red: 0xF0 / 255, green: 0x71 / 255, blue: 0x6F / 255)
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
    static let runningNS = rgb(0x6E / 255, 0xA0 / 255, 0xF2 / 255)
    static let running = adaptive(light: rgb(0.10, 0.38, 0.85), dark: runningNS)

    // Accents for text and marks, stepped darker on light for ≥ 4.5:1 on its cards.
    static let claudeNS = adaptiveNS(light: rgb(0.71, 0.33, 0.18), dark: rgb(0.85, 0.47, 0.34))
    static let claude = Color(nsColor: claudeNS)
    static let waiting = adaptive(light: rgb(0.60, 0.34, 0.0), dark: rgb(0xF0 / 255, 0xB4 / 255, 0x5C / 255))
    static let done = adaptive(light: rgb(0.11, 0.50, 0.31), dark: rgb(0x5D / 255, 0xC9 / 255, 0x8C / 255))
    static let mcp = adaptive(light: rgb(0.36, 0.31, 0.79), dark: rgb(0.56, 0.52, 0.91))
    static let failedNS = adaptiveNS(light: rgb(0.78, 0.16, 0.14), dark: rgb(0xF0 / 255, 0x71 / 255, 0x6F / 255))
    static let failed = Color(nsColor: failedNS)
    static let bitbucket = adaptive(light: rgb(0.0, 0.32, 0.80), dark: rgb(0x6E / 255, 0xA0 / 255, 0xF2 / 255))

    // Text.
    static let ink = adaptive(light: gray(0.0, 0.88), dark: gray(1.0, 0.92))
    static let ink2 = adaptive(light: gray(0.0, 0.72), dark: gray(1.0, 0.66))
    static let ink3 = adaptive(light: gray(0.0, 0.58), dark: gray(1.0, 0.50))

    // Surfaces: the body, the cards on it, and what sits on the cards.
    static let graphiteNS = rgb(0.067, 0.071, 0.082)
    static let surface = adaptive(light: gray(0.94), dark: graphiteNS)
    static let card = adaptive(light: gray(1.0), dark: gray(1.0, 0.05))
    static let panel = adaptive(light: gray(1.0), dark: gray(1.0, 0.05))
    static let hairline = adaptive(light: gray(0.0, 0.07), dark: gray(1.0, 0.09), strongLight: gray(0.0, 0.40), strongDark: gray(1.0, 0.45))
    static let inset = adaptive(light: gray(0.0, 0.04), dark: gray(0.0, 0.22))
    static let chip = adaptive(light: gray(0.0, 0.06), dark: gray(1.0, 0.08))
    static let track = adaptive(light: gray(0.0, 0.07), dark: gray(1.0, 0.09))

    // The words on a filled control.
    static let onSelected = adaptive(light: gray(1.0), dark: graphiteNS)

    // The greens of bars and the contribution grid.
    static let bar = adaptive(light: rgb(0.16, 0.62, 0.36), dark: rgb(0x5D / 255, 0xC9 / 255, 0x8C / 255, 0.8))
    static let grid = adaptive(light: rgb(0.16, 0.62, 0.36), dark: rgb(0x5D / 255, 0xC9 / 255, 0x8C / 255))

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
    static let ink = Color.white.opacity(0.92)
    static let ink2 = Color.white.opacity(0.66)
    static let ink3 = Color.white.opacity(0.50)
    static let claude = Palette.claudeHue
    static let claudeNS = rgb(0.85, 0.47, 0.34)
    static let waiting = Palette.waitingHue
    static let waitingNS = rgb(0xF0 / 255, 0xB4 / 255, 0x5C / 255)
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

/// The tools' names as the usage lists write them.
enum UsagePanel {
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
}

/// A window whose reset has passed says nothing about now.
func current(_ window: LimitWindow?, now: Double) -> LimitWindow? {
    guard let window, (window.resetsAt ?? .infinity) > now else { return nil }
    return window
}

/// Dev only: a preview can show any weekly level (`CLAUDE_NOTCH_PREVIEW_WEEKLY=90`).
func shownLimits(_ limits: ToolLimits?) -> ToolLimits? {
    guard CommandLine.arguments.contains("--preview"),
          let text = ProcessInfo.processInfo.environment["CLAUDE_NOTCH_PREVIEW_WEEKLY"], let used = Double(text) else { return limits }
    return ToolLimits(fiveHour: limits?.fiveHour, weekly: LimitWindow(usedPercent: used, resetsAt: nil, minutes: 10080),
                      plan: limits?.plan, at: limits?.at ?? Date().timeIntervalSince1970, source: "preview")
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
                .font(Typo.body(mono: true))
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(background(line.kind))
            }
        }
        .padding(.vertical, 8)
        .background(NotchInk().raised)
        .clipShape(.rect(cornerRadius: NotchSize.control, style: .continuous))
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
