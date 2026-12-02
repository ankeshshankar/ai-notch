import AppKit
import BoardCore
import Combine
import NotchCore
import SwiftUI

enum BoardTab: String { case releases = "Releases", app = "App" }

/// The board's state: what shows (rebuilt from the stores while it is open) and the header's controls.
@MainActor
final class ReleaseBoardModel: ObservableObject {
    @Published private(set) var snapshot = BoardSnapshot()
    @Published var query = ""
    @Published var searching = false
    @Published private(set) var scope: PipelinePrefs.Scope = .mine
    @Published private(set) var now = Date().timeIntervalSince1970
    @Published private(set) var tab: BoardTab = .releases

    let board: ReleaseBoardStore
    let app: AppTabStore
    let sessions: SessionStore?
    let builds: BuildStore?
    let reviews: ReviewStore?
    let prod: ProdStore?
    let fixture: Bool
    var close: () -> Void = {}
    private var cancellables = Set<AnyCancellable>()
    private var tick: Timer?

    init(board: ReleaseBoardStore, sessions: SessionStore?, builds: BuildStore?, reviews: ReviewStore?, prod: ProdStore?, fixture: Bool = false, app: AppTabStore? = nil) {
        self.app = app ?? AppTabStore(fixture: fixture)
        // The new app's live update, from the board's own EAS reading.
        self.app.liveUpdate = { [weak board] in
            guard let board, let insights = board.insights, insights.users > 0, let group = ProductionUpdates.latest(board.updates, channels: board.channelBranches) else { return (nil, nil) }
            let rate = insights.launches > 0 ? Double(insights.crashes) / Double(insights.launches) * 100 : nil
            return ("\(group.group.prefix(6)) \u{00B7} \(insights.users) users \u{00B7} \(insights.launches) launches", rate)
        }
        self.board = board; self.sessions = sessions; self.builds = builds; self.reviews = reviews; self.prod = prod; self.fixture = fixture
        scope = builds?.prefs.scope ?? .mine
        // A finished PostHog sign-in: flags and usage are read again at once.
        if !fixture {
            for name in [Notification.Name.posthogSignedIn, .linearSignedIn] {
                NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.board.refresh(force: true); self?.app.refresh() }
                }
            }
        }
        rebuild()
    }

    func setTab(_ new: BoardTab) {
        tab = new
        if new == .app { app.open() } else { app.close() }
    }

    func open() {
        board.setOpen(true)
        if tab == .app { app.open() }
        rebuild(refreshClock: true)
        var publishers: [AnyPublisher<Void, Never>] = [board.objectWillChange.map { _ in () }.eraseToAnyPublisher()]
        if let sessions { publishers.append(sessions.objectWillChange.map { _ in () }.eraseToAnyPublisher()) }
        if let builds { publishers.append(builds.objectWillChange.map { _ in () }.eraseToAnyPublisher()) }
        if let reviews { publishers.append(reviews.objectWillChange.map { _ in () }.eraseToAnyPublisher()) }
        if let prod { publishers.append(prod.objectWillChange.map { _ in () }.eraseToAnyPublisher()) }
        Publishers.MergeMany(publishers).debounce(for: .milliseconds(250), scheduler: RunLoop.main)
            .sink { [weak self] in MainActor.assumeIsolated { self?.rebuild() } }.store(in: &cancellables)
        tick = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.now = Date().timeIntervalSince1970 } }
    }

    func closed() {
        board.setOpen(false)
        app.close()
        cancellables.removeAll()
        tick?.invalidate()
        tick = nil
        query = ""
        searching = false
    }

    /// Rebuilds the snapshot from the stores. The stores publish on every tick (the sessions every
    /// second), so a snapshot equal to the one shown is dropped: assigning it would redraw all four
    /// columns for nothing. `now` moves with the 5 s tick, and here only when the board opens.
    func rebuild(refreshClock: Bool = false) {
        let time = Date().timeIntervalSince1970
        if refreshClock { now = time }
        let next: BoardSnapshot
        if fixture || sessions == nil {
            next = BoardFixture.snapshot(now: time)
        } else if let sessions, let builds, let reviews, let prod {
            next = BoardAssembler.live(sessions: sessions, builds: builds, reviews: reviews, prod: prod, board: board, now: time)
        } else { return }
        if next != snapshot { snapshot = next }
    }

    func setScope(_ new: PipelinePrefs.Scope) {
        scope = new
        builds?.setScope(new)
        rebuild()
    }

    var filter: String { query.trimmingCharacters(in: .whitespaces) }
    func matches(_ fields: String...) -> Bool { filter.isEmpty || BoardSearch.matches(filter, in: fields.joined(separator: " ")) }
}

private let panelFill = LinearGradient(colors: [Color(red: 28 / 255, green: 28 / 255, blue: 36 / 255).opacity(0.80), Color(red: 14 / 255, green: 14 / 255, blue: 20 / 255).opacity(0.88)], startPoint: .top, endPoint: .bottom)

private func ago(_ time: Double, now: Double) -> String { PRBadge.short(max(0, now - time)) + (now - time < 60 ? "" : " ago") }

struct ReleaseBoardView: View {
    @ObservedObject var model: ReleaseBoardModel
    @ObservedObject var board: ReleaseBoardStore
    @FocusState private var searchFocus: Bool

    var body: some View {
        let _ = BoardBench.bodies += 1
        ZStack {
            VStack(alignment: .leading, spacing: 12) {
                header
                if model.tab == .app {
                    AppTabView(store: model.app, now: model.now)
                } else {
                    tiles
                    columns
                }
            }
            .padding(18)
            // The shadow belongs to the panel's shape, not to its contents: on the whole panel every
            // change inside it (a clock, a bar) blurred a screen-sized shadow again.
            .background(RoundedRectangle(cornerRadius: 28, style: .continuous).fill(panelFill).shadow(color: .black.opacity(0.45), radius: 40, y: 18))
            .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(Color.white.opacity(0.10), lineWidth: 1))
            .padding(.horizontal, 36).padding(.top, 50).padding(.bottom, 36)
            .environment(\.colorScheme, .dark)
            if let pending = board.pending {
                Color.black.opacity(0.35).ignoresSafeArea().onTapGesture { if pending.phase != .sending { board.cancelPending() } }
                ConfirmSheet(board: board, pending: pending).transition(.scale(scale: 0.96).combined(with: .opacity))
            }
        }
        .animation(Motion.spring(0.3, 0.85), value: board.pending)
        .onReceive(NotificationCenter.default.publisher(for: .boardFocusSearch)) { _ in
            model.searching = true
            searchFocus = true
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 14) {
            Text("Release board").font(.system(size: 21, weight: .bold))
            HStack(spacing: 2) {
                segment(.releases); segment(.app)
            }
            .padding(3).background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.white.opacity(0.06)))
            if model.tab == .app { appHeaderControls } else { releasesHeaderControls }
            Spacer(minLength: 8)
            if model.tab == .app {
                HStack(spacing: 12) {
                    HStack(spacing: 5) { RoundedRectangle(cornerRadius: 2).fill(AppTabColors.old).frame(width: 9, height: 9); Text("Old app") }
                    HStack(spacing: 5) { RoundedRectangle(cornerRadius: 2).fill(AppTabColors.new).frame(width: 9, height: 9); Text("New app") }
                }.font(.system(size: 11)).foregroundStyle(.white.opacity(0.85))
            }
            VStack(alignment: .trailing, spacing: 1) {
                let stamp = model.tab == .app ? model.app.data.updatedAt : board.updatedAt
                Text(stamp > 0 ? "Updated \(ago(stamp, now: model.now))" : "Updating").font(.system(size: 11, weight: .medium))
                Text("Four-finger tap or \u{2303}\u{2325}B \u{00B7} Esc").font(.system(size: 10)).foregroundStyle(.secondary)
            }
            Button { model.close() } label: {
                Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).frame(width: 26, height: 26)
                    .background(Circle().fill(Color.white.opacity(0.09)))
            }.buttonStyle(.plain).help("Close (Esc)")
        }
        .foregroundStyle(.white)
    }

    private func segment(_ tab: BoardTab) -> some View {
        Button { model.setTab(tab) } label: {
            Text(tab.rawValue).font(.system(size: 12, weight: .semibold)).padding(.horizontal, 14).padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(model.tab == tab ? Color.white.opacity(0.16) : .clear))
                .foregroundStyle(model.tab == tab ? Color.white : Color.white.opacity(0.6))
        }.buttonStyle(.plain)
    }

    private var appHeaderControls: some View {
        HStack(spacing: 6) {
            Text(AppBrand.current.name).font(.system(size: 12, weight: .semibold)).padding(.horizontal, 12).padding(.vertical, 5)
                .background(Capsule().fill(Color.white.opacity(0.05))).foregroundStyle(.white.opacity(0.8))
            ForEach([7, 30, 90], id: \.self) { n in chip("\(n) days", model.app.days == n) { model.app.days = n } }
        }
    }

    private var releasesHeaderControls: some View {
        HStack(spacing: 14) {
            HStack(spacing: 4) {
                chip("Mine", model.scope == .mine) { model.setScope(.mine) }
                chip("All", model.scope == .all) { model.setScope(.all) }
            }
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search PRs, builds, tickets, pipelines", text: $model.query)
                    .textFieldStyle(.plain).font(.system(size: 13)).focused($searchFocus)
                Text("\u{2318}K").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                    .padding(.horizontal, 6).padding(.vertical, 2).background(Capsule().fill(Color.white.opacity(0.08)))
            }
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.07)))
            .frame(maxWidth: 420)
        }
    }

    private func chip(_ title: String, _ on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 12, weight: .semibold))
                .padding(.horizontal, 12).padding(.vertical, 5)
                .background(Capsule().fill(on ? Color.white.opacity(0.16) : Color.white.opacity(0.05)))
                .foregroundStyle(on ? Color.white : Color.white.opacity(0.6))
        }.buttonStyle(.plain)
    }

    // MARK: Tiles

    private var tiles: some View {
        Proportional(weights: [1.25, 1, 1.1, 0.9]) {
            agentsTile
            usageTile
            prodTile
            clusterTile
        }
        .frame(height: 172)
    }

    private func tile<Content: View>(_ title: String, hue: Color, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased()).font(.system(size: 10, weight: .bold)).tracking(0.8).foregroundStyle(hue)
            content()
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(0.055)))
    }

    fileprivate var agentsTile: some View {
        let agents = model.snapshot.agents
        let waiting = agents.filter(\.waiting).count
        return tile("Claude agents", hue: Palette.aiHue) {
            HStack(spacing: 8) {
                Text("\(Text("\(agents.count - waiting)").font(.system(size: 26, weight: .bold, design: .rounded)))\(Text(" running").font(.system(size: 12)).foregroundColor(.secondary))")
                if waiting > 0 {
                    Text("\(waiting) waiting").font(.system(size: 11, weight: .semibold)).foregroundStyle(Palette.waitingHue)
                        .padding(.horizontal, 8).padding(.vertical, 2).background(Capsule().fill(Palette.waitingHue.opacity(0.16)))
                }
            }
            if agents.isEmpty {
                Text("No agent is working").font(.system(size: 12)).foregroundStyle(.secondary)
            } else {
                VStack(spacing: 4) {
                    ForEach(agents.prefix(3)) { agent in
                        Button { jump(agent.id) } label: {
                            HStack(spacing: 6) {
                                Circle().fill(agent.waiting ? Palette.waitingHue : Palette.runningHue).frame(width: 6, height: 6)
                                Text(agent.project).font(.system(size: 11, weight: .semibold)).lineLimit(1)
                                Text(agent.line).font(.system(size: 11, weight: agent.waiting ? .medium : .regular)).foregroundStyle(agent.waiting ? Palette.waitingHue : .secondary).lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(agent.waiting ? Palette.waitingHue.opacity(0.14) : Color.white.opacity(0.05)))
                        }.buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func jump(_ id: String) {
        guard let session = model.sessions?.sessions.first(where: { $0.id == id }) else { return }
        model.close()
        Jump.to(session)
    }

    fileprivate var usageTile: some View {
        let u = model.snapshot.usage
        return tile("AI usage today", hue: Palette.aiHue) {
            Text(String(format: "$%.2f", u.cost)).font(.system(size: 26, weight: .bold, design: .rounded))
            Text("\(compact(u.tokens)) tokens \u{00B7} +\(u.added) \u{2212}\(u.removed) lines").font(.system(size: 11)).foregroundStyle(.secondary)
            if let weekly = u.weeklyPercent {
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text("Weekly limit").font(.system(size: 10)).foregroundStyle(.secondary)
                        Spacer()
                        Text("\(Int(weekly))%").font(.system(size: 10, weight: .semibold)).foregroundStyle(u.warn ? Palette.waitingHue : .white)
                    }
                    bar(weekly / 100, u.warn ? Palette.waitingHue : Palette.doneHue)
                }
            }
        }
    }

    fileprivate var prodTile: some View {
        let h = model.snapshot.health
        let (text, hue): (String, Color) = switch h.level {
        case .ok: ("Healthy", Palette.doneHue)
        case .warn: ("Degraded", Palette.waitingHue)
        case .alert: ("Alerting", Palette.failedHue)
        case .unknown: ("No reading", Palette.queuedHue)
        }
        return tile("Prod health", hue: Palette.datadogHue) {
            HStack(spacing: 8) {
                Circle().fill(hue).frame(width: 9, height: 9)
                Text(text).font(.system(size: 20, weight: .bold, design: .rounded))
            }
            ForEach(h.lines.prefix(3), id: \.self) { Text($0).font(.system(size: 11)).foregroundStyle(.secondary) }
        }
    }

    fileprivate var clusterTile: some View {
        let config = board.cluster
        let state = DevClusterSchedule.state(config, at: Date())
        return tile("Dev cluster", hue: Palette.bitbucketHue) {
            if config.enabled {
                HStack(spacing: 8) {
                    Circle().fill(state.isOn ? Palette.doneHue : Palette.queuedHue).frame(width: 9, height: 9)
                    Text(state.isOn ? "On" : "Off").font(.system(size: 20, weight: .bold, design: .rounded))
                }
                Text(state.isOn ? "Shuts down \(config.offFrom)" : "Starts \(config.offTo)").font(.system(size: 11)).foregroundStyle(.secondary)
                Text(DevClusterSchedule.left(state.minutesLeft)).font(.system(size: 11)).foregroundStyle(.secondary)
                if let reachable = board.reachable, state.isOn {
                    Text(reachable ? "Answers" : "No answer").font(.system(size: 10, weight: .semibold)).foregroundStyle(reachable ? Palette.doneHue : Palette.failedHue)
                }
            } else {
                Text("Hidden in builds.json").font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Columns

    private var columns: some View {
        Proportional(weights: [1.1, 1, 1, 1]) {
            easColumn
            prColumn
            pipelineColumn
            releaseColumn
        }
        .frame(maxHeight: .infinity)
    }

    private func badge(_ letters: String, _ hue: Color) -> some View {
        Text(letters).font(.system(size: 9, weight: .heavy)).foregroundStyle(hue)
            .frame(minWidth: 18).padding(.horizontal, 3).padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(hue.opacity(0.18)))
    }

    private func column<Content: View>(_ title: String, hue: Color, badge letters: String, summary: String? = nil, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                badge(letters, hue)
                Text(title).font(.system(size: 14, weight: .bold)).foregroundStyle(.white)
                Spacer()
                if let summary { Text(summary).font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary).lineLimit(1) }
            }
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 8) { content() }.frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.white.opacity(0.045)))
    }

    /// "1 running · 1 failed", for a column header.
    private func counts(_ states: [BuildState]) -> String? {
        let running = states.filter(\.isRunning).count, failed = states.filter { $0 == .failed }.count
        let parts = [running > 0 ? "\(running) running" : nil, failed > 0 ? "\(failed) failed" : nil].compactMap { $0 }
        return parts.isEmpty ? (states.isEmpty ? nil : "all done") : parts.joined(separator: " \u{00B7} ")
    }

    private func section(_ title: String, note: String? = nil, badge letters: String? = nil, hue: Color = .white) -> some View {
        HStack(spacing: 6) {
            if let letters { badge(letters, hue) }
            Text(title.uppercased()).font(.system(size: 9, weight: .bold)).tracking(0.8).foregroundStyle(.secondary)
            Spacer()
            if let note { Text(note).font(.system(size: 10)).foregroundStyle(.secondary) }
        }.padding(.top, 4)
    }

    private func empty(_ text: String) -> some View { Text(text).font(.system(size: 11)).foregroundStyle(.secondary).padding(.vertical, 2) }

    // EAS

    fileprivate var easColumn: some View {
        let s = model.snapshot
        return column("EAS", hue: Palette.easHue, badge: "E", summary: counts(s.easBuilds.map(\.state))) {
            section("Builds", note: s.easNote)
            let builds = s.easBuilds.filter { model.matches($0.title, $0.detail) }
            if builds.isEmpty { empty("No builds") }
            ForEach(builds.prefix(4)) { b in
                row(title: b.title, detail: b.detail, state: b.state, progress: b.progress, url: b.url)
            }
            section("Store submissions")
            if board.submissions.isEmpty { empty("None") }
            ForEach(board.submissions.prefix(3)) { sub in
                row(title: "\(sub.platform == "ios" ? "App Store" : "Play") \(sub.version ?? "")", detail: "\(sub.status.capitalized) \u{00B7} \(ago(sub.createdAt, now: model.now))", state: submissionState(sub.status), progress: nil, url: nil)
            }
            if let ins = board.insights {
                section("Live update", note: board.insightsLabel)
                HStack(spacing: 6) {
                    kpi("Users", compact(ins.users))
                    kpi("Launches", compact(ins.launches))
                    kpi("Crash", String(format: "%.2f%%", ins.crashPercent), warn: ins.crashPercent >= 1)
                }
            }
            section("Update history")
            if board.updates.isEmpty { empty(board.easUpdatesState == .ok ? "No updates" : "Not read yet") }
            ForEach(Array(board.updates.prefix(4).enumerated()), id: \.element.id) { index, u in
                updateRow(u, latest: index == 0, prTitles: s.prTitles)
            }
        }
    }

    private func submissionState(_ status: String) -> BuildState {
        switch status.uppercased() {
        case "FINISHED": return .succeeded
        case "ERRORED": return .failed
        case "CANCELED": return .canceled
        case "IN_QUEUE": return .queued
        default: return .running
        }
    }

    private func updateRow(_ u: EASUpdateGroup, latest: Bool, prTitles: [Int: String]) -> some View {
        let parts = UpdateTitle.parts(u.message)
        // A message that is only a hash reads as the PR title, else its label ("PR #47", "dev main"), else the branch.
        let title: String = {
            if !parts.isHash { return parts.text.isEmpty ? u.group : parts.text }
            if let pr = parts.pr, let name = prTitles[pr] { return "PR #\(pr): \(name)" }
            return parts.text.isEmpty ? u.branch : parts.text
        }()
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 12, weight: .medium)).lineLimit(1)
                HStack(spacing: 4) {
                    Text("\(u.branch) \u{00B7} \(ago(u.createdAt, now: model.now))").font(.system(size: 10)).foregroundStyle(.secondary)
                    ForEach(u.platforms.sorted(), id: \.self) { tag($0 == "ios" ? "iOS" : $0 == "android" ? "Android" : $0, Palette.easHue) }
                }
            }
            Spacer(minLength: 4)
            if u.isRollback { tag("Rolled back", Palette.waitingHue) }
            else if latest {
                tag("Latest", Palette.doneHue)
                if u.alsoGroups.isEmpty, let r = board.rollback(for: u) {
                    Button("Roll back\u{2026}") { board.ask(.rollback(r)) }.buttonStyle(.plain)
                        .font(.system(size: 10, weight: .semibold)).foregroundStyle(Palette.failedHue)
                }
            }
        }
        .padding(8).background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.white.opacity(0.05)))
    }

    // PRs

    fileprivate var prColumn: some View {
        let s = model.snapshot
        let review = s.toReview.filter { model.matches($0.title, $0.repo, $0.branch ?? "", "\($0.number)") }
        let mine = s.mine.filter { model.matches($0.title, $0.repo, $0.branch ?? "", "\($0.number)") }
        let tickets = s.tickets.filter { model.matches($0.id, $0.title) }
        return column("Pull requests", hue: Palette.prHue, badge: "PR", summary: "\(review.count) to review \u{00B7} \(mine.count) mine") {
            section("To review", note: "\(review.count)")
            if review.isEmpty { empty("Nothing to review") }
            ForEach(review.prefix(4)) { prRow($0) }
            section("Mine", note: "\(mine.count)")
            if mine.isEmpty { empty("None open") }
            ForEach(mine.prefix(4)) { prRow($0) }
            section("Linear \u{00B7} in progress", note: board.linearState.note, badge: "L", hue: Palette.linearHue)
            if board.linearState == .needsKey {
                Text("Add a Linear key in Setup to see tickets here.").font(.system(size: 11)).foregroundStyle(.secondary)
            } else if tickets.isEmpty { empty("None in progress") }
            ForEach(tickets.prefix(4)) { t in ticketRow(t) }
        }
    }

    private func prRow(_ p: BoardSnapshot.PR) -> some View {
        Button { open(p.url) } label: {
            HStack(spacing: 8) {
                dot(p.state)
                VStack(alignment: .leading, spacing: 2) {
                    Text(p.title).font(.system(size: 12, weight: .medium)).lineLimit(1)
                    HStack(spacing: 4) {
                        Text("\(p.repo) #\(p.number)").font(.system(size: 10)).foregroundStyle(.secondary)
                        ForEach(p.tags.prefix(2), id: \.self) { tag($0, p.tags.first == $0 ? Palette.prHue : Palette.queuedHue) }
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(8).background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.white.opacity(0.05)))
        }.buttonStyle(.plain)
    }

    private func ticketRow(_ t: BoardSnapshot.Ticket) -> some View {
        Button { open(t.url) } label: {
            HStack(spacing: 8) {
                Text(t.id).font(.system(size: 10, weight: .bold)).foregroundStyle(Palette.linearHue)
                    .padding(.horizontal, 6).padding(.vertical, 2).background(Capsule().fill(Palette.linearHue.opacity(0.16)))
                Text(t.title).font(.system(size: 12)).lineLimit(1)
                Spacer(minLength: 0)
                if let pr = t.pr { tag(pr, Palette.prHue) }
                if let state = t.buildState { dot(state) }
            }
            .padding(8).background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.white.opacity(0.05)))
        }.buttonStyle(.plain)
    }

    // Pipelines

    fileprivate var pipelineColumn: some View {
        let s = model.snapshot
        let runs = s.pipelines.filter { model.matches($0.title, $0.branch ?? "", $0.detail) }
        return column("Pipelines", hue: Palette.bitbucketHue, badge: "BB", summary: counts(runs.map(\.state))) {
            if let note = s.pipelineNote { Text(note).font(.system(size: 10)).foregroundStyle(.secondary) }
            if runs.isEmpty { empty("No runs") }
            ForEach(runs.prefix(6)) { run in pipelineRow(run) }
            section("Deploys")
            if s.deploys.isEmpty { empty("None") }
            ForEach(s.deploys) { d in
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(d.service).font(.system(size: 12, weight: .medium))
                        Text("\(d.version)\(d.when.map { " \u{00B7} " + ago($0, now: model.now) } ?? "")").font(.system(size: 10)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if !d.verdict.isEmpty { tag(d.verdict, d.verdict == "Healthy" ? Palette.doneHue : Palette.waitingHue) }
                }
                .padding(8).background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.white.opacity(0.05)))
            }
        }
    }

    private func pipelineRow(_ run: BoardSnapshot.Pipeline) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                dot(run.state)
                VStack(alignment: .leading, spacing: 1) {
                    Text(run.title).font(.system(size: 12, weight: .medium)).lineLimit(1)
                    Text([run.branch, run.detail].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " \u{00B7} ")).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            if !run.steps.isEmpty {
                HStack(spacing: 3) {
                    ForEach(Array(run.steps.enumerated()), id: \.offset) { _, step in
                        Capsule().fill(color(step.state, notRun: step.notRun)).frame(height: 4).help(step.name)
                    }
                }
            }
            if run.state == .failed || run.rerun != nil {
                HStack(spacing: 10) {
                    if let r = run.rerun { Button("Re-run\u{2026}") { board.ask(.rerun(r)) }.buttonStyle(.plain).foregroundStyle(Palette.runningHue) }
                    if let f = run.failure { Button("Copy error") { copy(f) }.buttonStyle(.plain).foregroundStyle(.secondary) }
                    Spacer(minLength: 0)
                }.font(.system(size: 10, weight: .semibold))
            }
        }
        .padding(8).background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.white.opacity(0.05)))
        .onTapGesture { open(run.url) }
    }

    // Release check

    fileprivate var releaseColumn: some View {
        let rows = board.release
        let needsStore = rows.contains { if case .storeBuild = $0.verdict { return true } else { return false } }
        return column("Release check", hue: Palette.waitingHue, badge: "R", summary: releaseSummary(rows)) {
            if rows.isEmpty {
                empty(board.releaseState == .idle ? "Reading repositories" : "No repository has a production marker")
            } else {
                let app = rows.first { $0.kind == .app }
                if let app {
                    verdictCard(app, needsStore: needsStore)
                }
                ForEach(rows) { r in releaseRow(r) }
            }
            section("Feature flags", note: board.posthogState == .needsKey ? "Sign in" : board.posthogState.note, badge: "PH", hue: Palette.posthogHue)
            if board.posthogState == .needsKey {
                Text("Sign in with PostHog in Setup to see rollout here.").font(.system(size: 11)).foregroundStyle(.secondary)
            } else {
                let keys = Set((board.flagsDev + board.flagsProd).map(\.key)).sorted()
                if keys.isEmpty { empty("No \(AppBrand.current.lowercased) flags") }
                ForEach(keys.filter { model.matches($0) }, id: \.self) { key in
                    flagRow(key, dev: board.flagsDev.first { $0.key == key }?.percent, prod: board.flagsProd.first { $0.key == key }?.percent)
                }
            }
        }
    }

    private func releaseSummary(_ rows: [ReleaseRow]) -> String? {
        let store = rows.filter { if case .storeBuild = $0.verdict { return true } else { return false } }.count
        let behind = rows.filter { $0.ahead > 0 }.count
        if rows.isEmpty { return nil }
        return store > 0 ? "\(store) need a store build" : behind > 0 ? "\(behind) ahead of prod" : "up to date"
    }

    private func verdictCard(_ r: ReleaseRow, needsStore: Bool) -> some View {
        let (title, detail, hue): (String, String, Color) = {
            switch r.verdict {
            case .storeBuild(let reasons, _, _): return ("Store build needed", reasons.prefix(2).joined(separator: ", "), Palette.waitingHue)
            case .ota: return ("OTA is enough", "\(r.ahead) commits, JS only", Palette.doneHue)
            case .upToDate: return ("Up to date", "Nothing since \(r.tag ?? "the tag")", Palette.doneHue)
            case .noTag: return ("Cannot compare", r.note ?? "", Palette.queuedHue)
            case .backend: return ("Backend release", "", Palette.waitingHue)
            }
        }()
        return VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 15, weight: .bold)).foregroundStyle(hue)
            if !detail.isEmpty { Text(detail).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(2) }
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(hue.opacity(0.14)))
    }

    private func releaseRow(_ r: ReleaseRow) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text(r.repo).font(.system(size: 12, weight: .medium))
                Text(r.note ?? r.tag.map { r.ahead == 0 ? "at \($0)" : "\(r.ahead) ahead of \($0)" } ?? "").font(.system(size: 10)).foregroundStyle(.secondary)
            }
            Spacer()
            switch r.verdict {
            case .storeBuild: tag("\(r.nativeFiles) native", Palette.waitingHue)
            case .ota: tag("OTA", Palette.doneHue)
            case .upToDate: tag("OK", Palette.doneHue)
            case .backend(let m): tag(m.isEmpty ? "Deploy" : "\(m.count) migration\(m.count == 1 ? "" : "s")", m.isEmpty ? Palette.doneHue : Palette.waitingHue)
            case .noTag: tag("?", Palette.queuedHue)
            }
        }
        .padding(8).background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.white.opacity(0.05)))
    }

    private func flagRow(_ key: String, dev: Int?, prod: Int?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(key).font(.system(size: 12, weight: .medium))
                Spacer()
                Text("dev \(dev.map { "\($0)%" } ?? "-") \u{00B7} prod \(prod.map { "\($0)%" } ?? "-")").font(.system(size: 10)).foregroundStyle(.secondary)
            }
            bar(Double(prod ?? 0) / 100, Palette.posthogHue)
        }
        .padding(8).background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.white.opacity(0.05)))
    }

    // MARK: Pieces

    private func row(title: String, detail: String, state: BuildState, progress: Double?, url: URL?) -> some View {
        Button { open(url) } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    dot(state)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title).font(.system(size: 12, weight: .medium)).lineLimit(1)
                        Text(detail).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                if let progress { bar(progress, Palette.runningHue) }
            }
            .padding(8).background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.white.opacity(0.05)))
        }.buttonStyle(.plain)
    }

    private func kpi(_ label: String, _ value: String, warn: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value).font(.system(size: 15, weight: .bold, design: .rounded)).foregroundStyle(warn ? Palette.failedHue : .white)
            Text(label).font(.system(size: 9)).foregroundStyle(.secondary)
        }
        .padding(8).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.white.opacity(0.05)))
    }

    private func tag(_ text: String, _ hue: Color) -> some View {
        Text(text).font(.system(size: 9, weight: .semibold)).foregroundStyle(hue).lineLimit(1)
            .padding(.horizontal, 6).padding(.vertical, 2).background(Capsule().fill(hue.opacity(0.16)))
    }

    private func color(_ state: BuildState?, notRun: Bool = false) -> Color {
        if notRun { return Color.white.opacity(0.12) }
        switch state {
        case .running: return Palette.runningHue
        case .succeeded: return Palette.doneHue
        case .failed: return Palette.failedHue
        case .paused: return Palette.waitingHue
        case .canceled: return Color.white.opacity(0.25)
        case .queued, nil: return Palette.queuedHue.opacity(0.5)
        }
    }

    private func dot(_ state: BuildState?) -> some View {
        Circle().fill(color(state)).frame(width: 8, height: 8)
    }

    private func bar(_ fraction: Double, _ hue: Color) -> some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.10))
                Capsule().fill(hue).frame(width: max(4, g.size.width * min(1, max(0, fraction))))
            }
        }.frame(height: 4)
    }

    private func compact(_ n: Int) -> String {
        n >= 1_000_000 ? String(format: "%.1fM", Double(n) / 1e6) : n >= 1000 ? String(format: "%.1fk", Double(n) / 1e3) : "\(n)"
    }

    private func open(_ url: URL?) {
        guard let url, url.scheme == "https" else { return }
        NSWorkspace.shared.open(url)
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

extension Notification.Name {
    static let boardFocusSearch = Notification.Name("info.ankeshshiv.notch.board-focus-search")
}

/// The confirm sheet: names the exact target, then sends.
struct ConfirmSheet: View {
    @ObservedObject var board: ReleaseBoardStore
    var pending: BoardPending

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(pending.title).font(.system(size: 16, weight: .bold))
            Text(pending.summary).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            switch pending.phase {
            case .asking:
                HStack {
                    Spacer()
                    Button("Cancel") { board.cancelPending() }.keyboardShortcut(.cancelAction)
                    Button(pending.title) { board.confirm() }.keyboardShortcut(.defaultAction)
                }
            case .sending:
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Sending").font(.system(size: 12)) }
            case .done(let text):
                Text(text).font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.doneHue)
                HStack { Spacer(); Button("Close") { board.cancelPending() }.keyboardShortcut(.defaultAction) }
            case .failed(let text):
                Text(text).font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.failedHue)
                HStack { Spacer(); Button("Close") { board.cancelPending() }.keyboardShortcut(.defaultAction) }
            }
        }
        .padding(20).frame(width: 420)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color(red: 0.12, green: 0.12, blue: 0.16)))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.white.opacity(0.12)))
        .shadow(radius: 30)
        .environment(\.colorScheme, .dark)
    }
}

/// Children side by side, each as wide as its weight says (the mockup's 1.25 / 1 / 1.1 / .9 grids).
struct Proportional: Layout {
    var weights: [Double]
    var spacing: CGFloat = 12

    private func widths(_ total: CGFloat, _ count: Int) -> [CGFloat] {
        let w = Array(weights.prefix(count))
        let sum = w.reduce(0, +)
        let free = max(0, total - spacing * CGFloat(max(0, count - 1)))
        return w.map { free * CGFloat($0 / max(sum, 0.001)) }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let total = proposal.width ?? 800
        let ws = widths(total, subviews.count)
        var height: CGFloat = 0
        for (view, w) in zip(subviews, ws) { height = max(height, view.sizeThatFits(.init(width: w, height: proposal.height)).height) }
        return CGSize(width: total, height: proposal.height ?? height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        for (view, w) in zip(subviews, widths(bounds.width, subviews.count)) {
            view.place(at: CGPoint(x: x, y: bounds.minY), anchor: .topLeading, proposal: .init(width: w, height: bounds.height))
            x += w + spacing
        }
    }
}

// MARK: Re-homing for the dashboard

/// One piece of the old board, drawn on its own so a dashboard pane can show it until its lane
/// replaces it. This is the only place the dashboard reaches into the board's private views.
struct LegacyBoardPart: View {
    enum Part { case agents, usage, prod, cluster, eas, pullRequests, pipelines, release }
    @ObservedObject var model: ReleaseBoardModel
    @ObservedObject var board: ReleaseBoardStore
    let part: Part

    var body: some View {
        let view = ReleaseBoardView(model: model, board: board)
        switch part {
        case .agents: view.agentsTile
        case .usage: view.usageTile
        case .prod: view.prodTile
        case .cluster: view.clusterTile
        case .eas: view.easColumn
        case .pullRequests: view.prColumn
        case .pipelines: view.pipelineColumn
        case .release: view.releaseColumn
        }
    }
}
