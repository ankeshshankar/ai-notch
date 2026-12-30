import BoardCore
import DashCore
import SwiftUI

// All checks (Releases > the menu > All checks): every check on the app and its services in one plain sentence, then one
// row each, worst first, with its limits; beside them what changed since the last look, and how late an alert can be.
// The checks come judged from `LaunchStore.checks`, the same ones Production, Releases and Today read.

struct ChecksPage: View {
    let model: ReleaseBoardModel
    let state: DashboardState
    let query: String
    @ObservedObject var feed: LaunchChecksFeed

    var body: some View {
        ChecksBoard(state: page, back: { state.pane = .builds }, open: { ChecksLink.open($0, state, model) }, again: { state.refresh() })
    }

    private var page: ChecksState {
        if model.fixture { return ChecksFixture.state("fine", query: query) }
        return ChecksState(feed.last, delays: ChecksState.delays(model.launch.config), query: query) { ChecksLink.of($0, model) }
    }
}

/// Where a check's row goes.
enum ChecksLink: Equatable {
    case web(URL, LinkSource)
    case setup
    case page(DashPane)

    @MainActor static func of(_ c: LaunchCheck, _ model: ReleaseBoardModel) -> ChecksLink {
        if c.gap == .setup { return .setup }
        return web(c, model) ?? .page(c.id.source == .eas ? .builds : .production)
    }

    @MainActor private static func web(_ c: LaunchCheck, _ model: ReleaseBoardModel) -> ChecksLink? {
        func item(_ source: LinkSource) -> ChecksLink? { DashboardLinks.items.first { $0.source == source }.map { .web($0.url, source) } }
        switch c.id.source {
        case .datadog:
            guard let site = BuildsConfig.current?.datadog?.site, let service = model.launch.config.map({ SafeLink.segment($0.api.service) }), !service.isEmpty else { return nil }
            return URL(string: "https://\(DatadogConfig.webHost(site))/apm/services/\(service)").map { .web($0, .datadog) }
        case .monitors:
            guard let prod = model.prod else { return nil }
            return DatadogConfig.monitorsListURL(site: prod.snapshot.site, query: prod.snapshot.monitorQuery).map { .web($0, .datadog) }
        case .posthogNew: return item(.posthog)
        default: return item(.expo)
        }
    }

    @MainActor static func open(_ row: ChecksState.Row, _ state: DashboardState, _ model: ReleaseBoardModel) {
        switch row.goes {
        case .web(let url, let source): SafeLink.open(url, for: source)
        case .setup: SetupWindowController.shared.show(page: row.check.asked == "Datadog" ? .production : nil)
        case .page(let pane): state.pane = pane
        }
    }

    /// What pressing it does: "Open in PostHog".
    func words(_ c: LaunchCheck) -> String {
        switch self { case .web: "Open in \(c.asked)"; case .setup: "Open Setup"; case .page(let p): "Open \(p.title)" }
    }
    var leaves: Bool { if case .web = self { true } else { false } }
}

/// The page from plain values.
struct ChecksState: Equatable {
    struct Row: Identifiable, Equatable { var check: LaunchCheck; var goes: ChecksLink; var id: String { check.id.rawValue } }
    struct Delay: Identifiable, Equatable { var id: String; var what: String; var time: String }
    var rows: [Row]
    var verdict: LaunchCheckVerdict
    /// The failing check the verdict's button opens.
    var first: Row?
    var total: Int
    var changes: [LaunchChange]
    var since: Double, readAt: Double
    var reading: Bool
    var delays: [Delay]
    var query: String

    init(_ r: LaunchChecksFeed.Reading, delays: [Delay], query: String = "", goes: (LaunchCheck) -> ChecksLink) {
        let words = query.trimmingCharacters(in: .whitespaces).lowercased(), all = LaunchCheck.order(r.checks).map { Row(check: $0, goes: goes($0)) }
        rows = all.filter { words.isEmpty || $0.check.name.lowercased().contains(words) }
        verdict = r.problem.map { LaunchCheckVerdict(hue: .grey, title: "The checks have no limits.", detail: $0.hasPrefix("launch.json") ? "\($0)." : "They come from launch.json: \($0).") }
            ?? .make(r.checks, changes: r.changes, since: r.since, clock: { $0 > 0 ? DKSource.clock($0) : "" })
        let one = verdict.first?.id
        first = all.first { $0.check.id == one }
        total = all.count; changes = r.changes; since = r.since; readAt = r.readAt; reading = r.reading; self.delays = delays; self.query = words
    }

    /// The worst case between a problem and its alert: how often each source is asked.
    static func delays(_ c: LaunchConfig?) -> [Delay] {
        guard let p = c?.polling else { return [] }
        func time(_ s: Double) -> String { s.truncatingRemainder(dividingBy: 60) == 0 ? "\(Int(s / 60)) min" : "\(Int(s)) s" }
        return [.init(id: "Datadog", what: "Server and monitors", time: time(p.datadogSeconds)), .init(id: "PostHog", what: "Sign-in", time: time(p.posthogSeconds)),
                .init(id: "Expo Observe", what: "App errors and speed", time: time(p.observeSeconds))]
    }
}

struct ChecksBoard: View {
    let state: ChecksState
    var back: () -> Void = {}
    var open: (ChecksState.Row) -> Void = { _ in }
    var again: () -> Void = {}
    @Environment(\.dkSmall) private var small

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DK.gap) {
                VStack(alignment: .leading, spacing: 8) { way; verdict }
                HStack(alignment: .top, spacing: 0) {
                    list
                    DKColumnRule(gap: small ? 14 : 16)
                    beside.containerRelativeFrame(.horizontal, alignment: .topLeading) { w, _ in w < DK.smallWidth ? 262 : w < 1160 ? 300 : 352 }
                }
                .fixedSize(horizontal: false, vertical: true).dkPanel()
            }
            .padding(.horizontal, DK.pageSide(small)).padding(.bottom, DK.pageBottom(small))
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    /// The way back, and how fresh the checks are. The page's name is in the bar over it.
    private var way: some View {
        HStack(spacing: 10) {
            DKLink("Releases", symbol: "chevron.left", action: back).accessibilityLabel("Back to Releases")
            Spacer(minLength: 0)
            if state.reading { DKSourceNote(.reading, what: "the checks") }
            else {
                if state.readAt > 0 { Text("Read at \(DKSource.clock(state.readAt))").font(.dk(.rowSub)).foregroundStyle(DK.ink3).fixedSize() }
                DKLink("Read again", action: again)
            }
        }
        .frame(height: 20)
    }

    private var verdict: some View {
        HStack(spacing: 14) {
            switch state.verdict.hue {
            case .ok: DKMark(.done, size: 26)
            case .warn: Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 23)).foregroundStyle(DK.amber).frame(width: 26).accessibilityHidden(true)
            case .bad: DKMark(.failed, size: 26)
            case .grey: Image(systemName: "questionmark.circle.fill").font(.system(size: 26)).foregroundStyle(DK.ink3).frame(width: 26).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(state.verdict.title).font(.dk(.title)).foregroundStyle(DK.ink1).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                DKWords(state.verdict.detail).font(.dk(.body)).foregroundStyle(DK.ink2)
            }
            .layoutPriority(1)
            Spacer(minLength: 0)
            if let row = state.first {
                Button(row.goes.words(row.check)) { open(row) }.buttonStyle(.dk(main: true)).fixedSize()
                    .accessibilityLabel("\(row.goes.words(row.check)): \(row.check.name)")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).dkPanel(v: 16)
    }

    // MARK: The checks

    private var list: some View {
        VStack(alignment: .leading, spacing: 0) {
            DKHeading("Checks", count: state.total, note: "Worst first").padding(.bottom, 8)
            if state.rows.isEmpty { quiet(state.query.isEmpty ? "No check was read yet." : "No check has \u{201C}\(state.query)\u{201D} in its name.") }
            ForEach(state.rows) { row($0) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func quiet(_ text: String) -> some View { Text(text).font(.dk(.body)).foregroundStyle(DK.ink2).padding(.top, 4).padding(.bottom, 6) }

    private func row(_ r: ChecksState.Row) -> some View {
        let c = r.check
        return Button { open(r) } label: {
            HStack(spacing: 10) {
                mark(c.hue, 14).frame(width: 16)
                Text(c.name).font(.dk(.row)).foregroundStyle(DK.ink1).fixedSize().frame(width: small ? 94 : 108, alignment: .leading)
                VStack(alignment: .leading, spacing: 2) {
                    DKWords(c.value).font(.dk(.body)).foregroundStyle(c.hue == .bad ? DK.red : c.hue == .warn ? DK.amber : c.hue == .grey ? DK.ink2 : DK.ink1)
                    DKWords(c.limit).font(.dk(.rowSub)).foregroundStyle(DK.ink3)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: r.goes.leaves ? "arrow.up.forward" : "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(DK.ink3).accessibilityHidden(true)
            }
            .frame(height: 48).dkRule()
        }
        .buttonStyle(PageRowStyle(out: 8))
        .help(help(r))
        .accessibilityLabel("\(c.name), \(word(c))").accessibilityValue("\(c.value). \(c.limit)").accessibilityHint(r.goes.words(c))
    }

    /// The source's own words, when it failed.
    private func help(_ r: ChecksState.Row) -> String {
        if case .failed(let why)? = r.check.gap { return "\(r.goes.words(r.check)). \(r.check.asked): \(why)" }
        return r.goes.words(r.check)
    }

    private func word(_ c: LaunchCheck) -> String { switch c.hue { case .bad: "problem"; case .warn: "needs a look"; case .ok: "fine"; case .grey: c.gap == nil ? "not known" : "not read" } }
    @ViewBuilder private func mark(_ h: LHue, _ size: CGFloat) -> some View {
        switch h {
        case .bad: DKMark(.failed, size: size)
        case .warn: Image(systemName: "exclamationmark.triangle.fill").font(.system(size: size * 0.9)).foregroundStyle(DK.amber).frame(width: size, height: size)
        case .ok: DKMark(.done, size: size)
        case .grey: DKMark(.idle, size: size)
        }
    }

    // MARK: Beside them

    @ViewBuilder private var beside: some View {
        VStack(alignment: .leading, spacing: 20) {
            changed
            if !state.delays.isEmpty { delays }
        }
    }

    private var changed: some View {
        VStack(alignment: .leading, spacing: 0) {
            DKHeading(state.since > 0 ? "What changed since \(since)" : "What changed").padding(.bottom, 8)
            if state.changes.isEmpty { quiet(state.readAt > 0 ? "Nothing changed." : "Not known until the checks are read.") }
            ForEach(state.changes) { c in
                HStack(spacing: 10) { mark(c.hue, 14).frame(width: 16); DKWords(c.text).font(.dk(.body)).foregroundStyle(DK.ink1).layoutPriority(1); Spacer(minLength: 0) }.frame(height: 34).dkRule()
            }
        }
    }
    private var since: String { DKSource.clock(state.since) }

    private var delays: some View {
        VStack(alignment: .leading, spacing: 0) {
            DKHeading("How late an alert can be")
            Text("The worst case between a problem and its alert.").font(.dk(.rowSub)).foregroundStyle(DK.ink2).padding(.top, 3).padding(.bottom, 8)
            ForEach(state.delays) { d in
                HStack(spacing: 6) {
                    Text(d.id).font(.dk(.row)).foregroundStyle(DK.ink1).fixedSize()
                    DKWords(d.what).font(.dk(.rowSub)).foregroundStyle(DK.ink3).layoutPriority(1)
                    Spacer(minLength: 0)
                    Text(d.time).font(.dk(.row)).foregroundStyle(DK.ink1).fixedSize()
                }.frame(height: 34).dkRule()
            }
        }
    }
}
