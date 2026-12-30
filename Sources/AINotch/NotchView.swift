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
    /// Status, one set app-wide: running, queued (a grey ring), success, failed, waiting.
    static let runningHue = Color(red: 0x6E / 255, green: 0xA0 / 255, blue: 0xF2 / 255)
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
                Text("lines per day").font(Typo.body()).foregroundStyle(Palette.ink3)
                InfoMark(text: "From the edits in Claude Code's transcripts, helpers included, by git repository; files outside a repository are left out. Git counts every commit in those repositories, on any branch, by anyone and any tool, once each, without lockfiles.")
                Spacer()
            }
            HStack(alignment: .top, spacing: 32) {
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
            repos(since: monthStart).padding(.top, 8)
        }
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
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(Typo.body()).foregroundStyle(Palette.ink3)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("+\(compactTokens(tally.added))").font(Typo.figure(.semibold, digits: true)).foregroundStyle(Palette.done)
                Text("−\(compactTokens(tally.removed))").font(Typo.title(.medium, digits: true)).foregroundStyle(Palette.failed)
                Text("\(compactTokens(tally.files)) edits").font(Typo.body(digits: true)).foregroundStyle(Palette.ink3)
            }
            if let git, !git.isEmpty {
                Text("git +\(compactTokens(git.added)) −\(compactTokens(git.removed))").font(Typo.body(digits: true)).foregroundStyle(Palette.ink3)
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
            Text(date).font(Typo.body(.medium)).foregroundStyle(Palette.ink)
            if tally.isEmpty {
                Text("No edits").font(Typo.body()).foregroundStyle(Palette.ink3)
            } else {
                Text("+\(tally.added) −\(tally.removed) · \(tally.files) edits · \(names)")
                    .font(Typo.body(digits: true)).foregroundStyle(Palette.ink2).lineLimit(1)
            }
            Spacer(minLength: 4)
            if !committed.isEmpty {
                Text("git +\(compactTokens(committed.added)) −\(compactTokens(committed.removed))")
                    .font(Typo.body(digits: true)).foregroundStyle(Palette.ink3).fixedSize()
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
            PanelTitle(text: "Repositories · 30 days")
            ForEach(Array(top), id: \.key) { repo, tally in
                var committed = LineTally()
                let _ = git[repo].map { for (key, t) in $0 where key >= day { committed.add(t) } }
                HStack(spacing: 8) {
                    Text((repo as NSString).lastPathComponent).font(Typo.subtitle()).foregroundStyle(Palette.ink).lineLimit(1)
                        .frame(width: 150, alignment: .leading)
                    NotchBar(part: Double(tally.added) / Double(max(most, 1)), color: NotchInk().ink3)
                    Text("+\(compactTokens(tally.added)) −\(compactTokens(tally.removed))").font(Typo.body(.medium, digits: true)).foregroundStyle(Palette.ink)
                        .frame(width: 96, alignment: .trailing)
                    Text(committed.isEmpty ? "git —" : "git +\(compactTokens(committed.added))").font(Typo.body(digits: true)).foregroundStyle(Palette.ink3)
                        .frame(width: 72, alignment: .trailing)
                }
                .frame(height: 24)
            }
        }
    }
}

/// How full a limit is, as a colour: calm, then amber from 70%, red from 90%.
func limitColor(_ percent: Double) -> Color {
    percent >= 90 ? Palette.failed : percent >= 70 ? Palette.waiting : Palette.done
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

/// The agent's name in its colour: "Claude Code", "Cursor Agent", "Codex", "Gemini CLI", or the
/// name of one the process watcher saw or that reported itself.
struct EngineTag: View {
    var kind: AgentKind

    var body: some View {
        Text(kind.name).font(Typo.body(.medium)).foregroundStyle(Palette.ink2).lineLimit(1).fixedSize()
    }
}

/// A row one step lighter under the pointer, and one more while pressed.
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
            .background { RoundedRectangle(cornerRadius: NotchSize.control, style: .continuous).fill(isPressed ? NotchInk().hover : hovered ? NotchInk().raised : .clear).padding(.horizontal, -8) }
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

/// Stop, Pause or Resume, and Note, in a session's open details. A watched agent's Stop quits it, so it takes a second click.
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
                    Text(AgentControls.troubleText).font(Typo.body(.medium)).foregroundStyle(Palette.failed)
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
                        if confirmQuit { RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Palette.failed, lineWidth: 1) }
                    }
                }
            }
        }
    }

    private func icon(_ symbol: String, tint: Color = Palette.ink2, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(Typo.body(.medium)).foregroundStyle(tint)
                .frame(width: 28, height: 24)
                .background(NotchInk().raised, in: .rect(cornerRadius: 6, style: .continuous))
                .contentShape(Rectangle())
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

/// What a session's details add to its row in the tree: what it does this moment and what that costs, the controls, then
/// everything else its state knows, a label and a value to a line. Its name, state and time are on the row above.
struct SessionDetails: View {
    var controls: AgentControls
    var session: SessionState
    /// The chat's name, as its editor lists it.
    var title: String
    var now: Double
    /// This session's tokens and cost, its subagents' included, and their share of it.
    var usage: TokenTally?
    var agentUsage: TokenTally?
    /// Its recent spend and prompt cache.
    var live: LiveSpend?
    /// Prod while it settles after this session's push or deploy.
    var prodWatch: ProdWatch?
    /// The session folder's git state, and the latest CI run on its branch.
    var git: SessionGit?
    var ci: CIMark?
    /// Where the session works when that is another checkout (a linked worktree) than its start
    /// folder; `git` is then that folder's. And the subagents working in other worktrees, by id.
    var work: SessionWork?
    var agentWork: [String: SessionWork] = [:]

    private struct Fact: Identifiable {
        var id: String
        var text: String
        var color = Palette.ink2
        var help: String?
        var open: (() -> Void)?
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                activity
                Spacer(minLength: 8)
                pace
                RowControls(controls: controls, session: session, title: title)
            }
            .frame(minHeight: 28)
            ForEach(facts) { fact in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(fact.id).foregroundStyle(Palette.ink3).frame(width: 88, alignment: .leading)
                    if let open = fact.open {
                        Button(action: open) { Text(fact.text).foregroundStyle(fact.color).underline().contentShape(Rectangle()) }.buttonStyle(.plain)
                    } else {
                        Text(fact.text).foregroundStyle(fact.color).monospacedDigit().fixedSize(horizontal: false, vertical: true)
                    }
                }
                .font(Typo.body())
                .padding(.vertical, 2)
                .help(fact.help ?? "")
                .accessibilityElement(children: fact.open == nil ? .combine : .contain)
            }
        }
    }

    /// While it works, what it spends a minute; while idle, how long its prompt cache stays warm.
    @ViewBuilder private var pace: some View {
        if session.phase != .idle, let rate = live?.perMinute(now: now, since: session.turnStartedAt) {
            Text("\(money(rate))/min").font(Typo.body(.medium, digits: true)).foregroundStyle(Palette.ink3)
                .lineLimit(1).fixedSize()
                .help("This chat's replies, helpers included, over the last 10 minutes (or this turn, if shorter), at API prices.")
        } else if session.phase == .idle, let cold = session.promptCacheExpiresAt ?? live?.coldAt, cold > now {
            Text("cache \(cold - now >= 60 ? "\(Int(((cold - now) / 60).rounded(.up)))m" : "\(Int(cold - now))s")").font(Typo.body(.medium, digits: true))
                .foregroundStyle(cold - now < 300 ? Palette.waiting : Palette.ink3)
                .lineLimit(1).fixedSize()
                .help("The prompt cache stays warm \(elapsed(cold - now)) more, renewed by each reply. A prompt after that re-reads the whole chat memory at the full input price.")
        }
    }

    private var activity: some View {
        let (text, color) = moment
        return Text(text).font(Typo.subtitle(.medium, digits: true)).foregroundStyle(color).lineLimit(1).truncationMode(.tail)
    }

    private var moment: (String, Color) {
        if controls.isStopping(session) { return ("Stopping before its next step", Palette.failed) }
        if controls.isPaused(session) { return (session.id.hasPrefix("watch-") ? "Paused" : "Paused: its next step waits for you", Palette.waiting) }
        // Claude is summarising the conversation to free its context (PreCompact until PostCompact).
        if session.isCompacting(at: now) { return ("Compacting chat memory…", Palette.ink) }
        switch session.phase {
        case .waiting:
            return ("Waiting for \(session.waitingFor ?? "you")", Palette.waiting)
        case .working:
            if let tool = session.current { return ("\(label(tool)) \(elapsed(now - tool.since))", Palette.ink) }
            if let last = session.lastTool { return ("last ▸ \(label(last)) · \(elapsed(now - last.since)) ago", Palette.ink2) }
            return ("Thinking…", Palette.ink2)
        case .idle:
            if session.isFailed { return (session.failureText + (session.failedAt.map { " · \(elapsed(now - $0)) ago" } ?? ""), Palette.failed) }
            return (session.finishedAt.map { "Done \(elapsed(now - $0)) ago" } ?? "Idle", Palette.ink2)
        }
    }

    /// Everything else the session's state knows. A line that says how things stand carries that colour.
    private var facts: [Fact] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var rows: [Fact] = []
        if let from = session.secondaryProject {
            rows.append(Fact(id: "Project", text: "\(session.project) from \(from)"))
        } else if session.project == "multi-repo" {
            rows.append(Fact(id: "Project", text: "\(session.project) · \(session.roots?.count ?? 0) folders"))
        } else if title != session.project {
            rows.append(Fact(id: "Project", text: session.project))
        }
        rows += [
            Fact(id: "Folder", text: session.cwd.replacingOccurrences(of: home, with: "~")),
            Fact(id: "Runs in", text: session.isCursorAgent ? "Cursor's own agent"
                : "\(session.kind.name) · \(AppInfo.of(session.appBundleId)?.name ?? (session.kind == .claude ? session.entrypoint : nil) ?? "terminal")"),
            Fact(id: "Model", text: session.model.map { "\(modelName($0)) · \($0)" } ?? "—"),
            Fact(id: "Chat", text: "started \(elapsed(now - session.startedAt)) ago · \(session.toolCount) tool calls"),
        ]
        if session.phase == .working, let turn = session.turnStartedAt {
            rows.append(Fact(id: "This turn", text: "running \(elapsed(now - turn))"))
        }
        if let usage, !usage.isEmpty {
            rows.append(Fact(id: "Tokens", text: "\(compactTokens(usage.total)) · in \(compactTokens(usage.input)) · out \(compactTokens(usage.output)) · cache write \(compactTokens(usage.cacheWrite)) · cache read \(compactTokens(usage.cacheRead))"))
            var cost = "≈\(money(usage.cost))"
            if let agentUsage, !agentUsage.isEmpty { cost += " · helpers \(money(agentUsage.cost))" }
            rows.append(Fact(id: "Cost", text: cost))
        } else if session.isCursorAgent {
            rows.append(Fact(id: "Tokens", text: "not reported by Cursor"))
        }
        if session.isFailed {
            rows.append(Fact(id: "Failed", text: "\(session.failure ?? "unknown"). Ends with your next message."))
        }
        if let line = ContextText.detail(session) {
            let level = session.contextLevel
            rows.append(Fact(id: "Chat memory", text: line, color: level == .strong ? Palette.failed : level == .warn ? Palette.waiting : Palette.ink2))
        }
        if session.isCompacting(at: now), let since = session.compactingSince { rows.append(Fact(id: "Compacting", text: "for \(elapsed(now - since))")) }
        if let git, let line = GitMarks.fullLine(git) { rows.append(Fact(id: "Git", text: line)) }
        if let work { rows.append(Fact(id: "Worktree", text: work.line)) }
        let others = agentWork.values.filter { $0.dir != work?.dir }
        if !others.isEmpty { rows.append(Fact(id: "Helpers' worktrees", text: others.map { "\(GitMarks.branchText($0.git) ?? "?") (\($0.name))" }.sorted().joined(separator: " · "))) }
        if let ci {
            rows.append(Fact(id: "CI", text: "\(ci.name) · \(ci.word) · \(elapsed(now - ci.at)) ago", color: ci.state == .failed ? Palette.failed : ci.state == .passed ? Palette.done : Palette.ink2,
                             help: "Opens it") { SafeLink.open(ci.url, for: ci.source == .pipelines ? .bitbucket : .expo) })
        }
        if let prodWatch { rows.append(prodFact(prodWatch)) }
        if let took = session.lastTurnSeconds { rows.append(Fact(id: "Last turn", text: "took \(elapsed(took))")) }
        if let last = session.lastTool, session.phase != .working || session.current != nil {
            rows.append(Fact(id: "Last tool", text: "\(label(last)) · \(elapsed(now - last.since)) ago"))
        }
        let finished = session.agents.filter { !$0.isRunning }
        if !session.agents.isEmpty {
            rows.append(Fact(id: "Helpers", text: "\(session.runningAgents.count) running · \(finished.filter { $0.outcome == .done }.count) done · \(finished.filter { $0.outcome == .failed }.count) failed · \(finished.filter { $0.outcome == .stopped }.count) stopped"))
        }
        if !session.mcp.isEmpty {
            rows.append(Fact(id: "MCP", text: session.mcp.sorted { $0.value > $1.value }.prefix(12).map { "\($0.key) \($0.value)" }.joined(separator: " · ")))
        }
        if let line = CommandsStore.shared.counts(for: session.id)?.line { rows.append(Fact(id: "Background", text: line)) }
        else if session.backgroundTasks > 0 { rows.append(Fact(id: "Background", text: "\(session.backgroundTasks) tasks running")) }
        if let todos = session.todos, !todos.isEmpty {
            rows.append(Fact(id: "To-dos", text: todos.map { "\($0.status == .completed ? "✓" : $0.status == .inProgress ? "▸" : "·") \($0.content)" }.joined(separator: "\n")))
        }
        return rows
    }

    private func prodFact(_ watch: ProdWatch) -> Fact {
        let (color, state): (Color, String) = switch watch.level {
        case .unknown: (Palette.ink2, "no answer yet")
        case .ok: (Palette.done, "all OK")
        case .warn: (Palette.waiting, "warning")
        case .alert: (Palette.failed, watch.alerting.map { "alerting: \($0)" } ?? "alerting")
        }
        return Fact(id: "Production", text: "\(elapsed(now - watch.since)) after \(watch.what): \(state)", color: color,
                    help: "For 20 minutes after this chat ran \(watch.what), its row shows how production does: your Datadog monitors, incidents and numbers. It does not know which service the push went to.")
    }

    private func label(_ tool: ToolNow) -> String {
        tool.server.map { "\($0) · \(tool.shortName)" } ?? tool.name
    }
}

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
        case .strong: text += " · nearly full"
        }
        return text
    }
}

/// A session row's terminal count: how many background tasks the chat runs (the transcript's, else the
/// Stop event's); hover lists their texts, a click opens Commands.
struct TaskCountChip: View {
    var session: SessionState
    var open: (() -> Void)?
    @ObservedObject private var commands = CommandsStore.shared

    var body: some View {
        let count = commands.runningCount(for: session)
        if count > 0 {
            let texts = commands.texts(for: session.id)
            Button { open?() } label: {
                HStack(spacing: 3) {
                    Image(systemName: "terminal").font(Typo.label(.semibold)).decorative()
                    Text("\(count)").font(Typo.body(.semibold, digits: true))
                }
                .foregroundStyle(Palette.ink3).lineLimit(1).frame(height: 24).contentShape(Rectangle())
            }
            .buttonStyle(.plain).fixedSize()
            .help(texts.isEmpty ? BackgroundWords.full(count) : (["Background tasks"] + texts).joined(separator: "\n"))
            .ax("Background tasks", value: "\(count) running")
        }
    }
}
