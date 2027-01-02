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
    /// The machine guard's store, for the Machine page and its mark in the bar.
    weak var machine: MachineStore?
    var close: () -> Void = {}
    private var cancellables = Set<AnyCancellable>()
    private var tick: Timer?
    /// The health checks' reads and rows; started once with the app.
    private(set) lazy var launch = LaunchStore(model: self)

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
            next = BoardSnapshot()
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

extension Notification.Name {
    static let boardFocusSearch = Notification.Name("info.ankeshshiv.notch.board-focus-search")
}

/// The confirm sheet: names the exact target, then sends.
struct ConfirmSheet: View {
    @ObservedObject var board: ReleaseBoardStore
    var pending: BoardPending

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(pending.title).font(.dk(.title)).foregroundStyle(DK.ink1).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
            Text(pending.summary).font(.dk(.body)).foregroundStyle(DK.ink2).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                switch pending.phase {
                case .asking:
                    Spacer()
                    Button("Cancel") { board.cancelPending() }.buttonStyle(.dk).keyboardShortcut(.cancelAction)
                    Button(pending.title, action: HeldKey.once { board.confirm() }).buttonStyle(.dkMain).keyboardShortcut(.defaultAction)
                case .sending:
                    DashSpinner(); Text("Sending").font(.dk(.body)).foregroundStyle(DK.ink2)
                case .done(let text): end(text, .done)
                case .failed(let text): end(text, .failed)
                }
            }
            .frame(minHeight: 32).padding(.top, 12)
        }
        .padding(20).frame(width: 420, alignment: .leading)
        .dkSheet()
    }

    @ViewBuilder private func end(_ text: String, _ tone: DKTone) -> some View {
        DKMark(tone, size: 14)
        Text(text).font(.dk(.row)).foregroundStyle(DK.ink1).fixedSize(horizontal: false, vertical: true)
        Spacer(minLength: 12)
        Button("Close") { board.cancelPending() }.buttonStyle(.dkMain).keyboardShortcut(.defaultAction)
    }
}
