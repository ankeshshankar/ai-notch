import BoardCore
import Combine
import DashCore
import SwiftUI

/// Reads the stores into the page's values, and only while the page can be seen. It starts nothing: the stores poll on
/// their own, and the page's one read of its own is `git log`.
@MainActor
final class ReleasesPageModel: ObservableObject {
    @Published private(set) var snapshot = ReleasesSnapshot()

    private weak var model: ReleaseBoardModel?
    private let git = ReleasesGit()
    private var repos: [ReleasesRepo]?
    private var changes: [String: ReleasesGit.Answer] = [:]
    private var asked: [ReleasesRange] = [], askedAt: Double = 0
    /// What `changes` answers.
    private var answered: [ReleasesRange] = []
    private var isVisible = false
    private var appGoodAt: Double?
    private var cancellables = Set<AnyCancellable>()
    private var clock: Timer?
    private var reading: Task<Void, Never>?

    init(_ model: ReleaseBoardModel) { self.model = model }
    /// Fixed data, for pictures and checks.
    init(_ sample: ReleasesInput) { snapshot = sample.snapshot() }

    func setVisible(_ on: Bool) {
        guard on != isVisible, let model else { return }
        isVisible = on
        clock?.invalidate(); clock = nil; cancellables.removeAll(); reading?.cancel(); reading = nil
        guard on else { return }
        askedAt = 0
        rebuild()
        clock = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.rebuild() } }
        clock?.tolerance = 4
        var feeds: [AnyPublisher<Void, Never>] = [model.board.objectWillChange.map { _ in () }.eraseToAnyPublisher()]
        if let b = model.builds { feeds.append(b.objectWillChange.map { _ in () }.eraseToAnyPublisher()) }
        let launch = model.launch
        feeds.append(launch.$gate.dropFirst().removeDuplicates().map { _ in () }.eraseToAnyPublisher())
        feeds.append(launch.checks.$last.dropFirst().map { _ in () }.eraseToAnyPublisher())
        Publishers.MergeMany(feeds).debounce(for: .milliseconds(400), scheduler: RunLoop.main)
            .sink { [weak self] in MainActor.assumeIsolated { self?.rebuild() } }.store(in: &cancellables)
    }

    private func rebuild() {
        guard isVisible, let model else { return }
        let input = live(model), next = input.snapshot()
        if next != snapshot { snapshot = next }
        readMore(input)
    }

    private func live(_ model: ReleaseBoardModel) -> ReleasesInput {
        let now = Date().timeIntervalSince1970, board = model.board, launch = model.launch
        var i = ReleasesInput(now: now)
        i.runs = model.builds?.bitbucket.runs ?? []
        i.runsSource = Self.source(model.builds?.bitbucketOn == true ? model.builds?.bitbucket : nil, now: now)
        i.builds = board.easBuilds(); i.submissions = board.submissions; i.submissionsRead = board.submissionsRead
        i.updates = board.updates; i.channels = board.channelBranches
        if board.easUpdatesState == .ok, board.updatedAt > 0 { appGoodAt = board.updatedAt }
        i.appSource = Self.source(board.easUpdatesState, at: board.updatedAt, good: appGoodAt, now: now)
        i.gate = launch.gate; i.target = launch.target
        let checks = launch.checks.last.checks.filter { $0.id != .release }
        i.health = checks.allSatisfy { $0.gap == .reading } ? nil : LaunchCheck.worst(checks)
        i.release = board.release
        if let b = model.builds { i.troubles = ReleasesTrouble.of(b.health, eas: b.easOn, bitbucket: b.bitbucketOn) }
        i.repos = repos ?? []
        i.take(changes, for: answered)
        return i
    }

    /// The settings and the code's history: files and `git`, so never on the main thread.
    private func readMore(_ input: ReleasesInput) {
        let ranges = input.ranges
        guard reading == nil, repos == nil || ranges != asked || input.now - askedAt > 60 else { return }
        let first = repos == nil, git = git
        if !first { asked = ranges; askedAt = input.now }
        reading = Task { [weak self] in
            let found = first ? await Task.detached(priority: .userInitiated) { Self.readRepos() }.value : nil
            let answers = first ? [:] : await git.read(ranges)
            guard let self, !Task.isCancelled else { return }
            self.reading = nil
            if let found { self.repos = found } else { self.changes = answers; self.answered = ranges }
            self.rebuild()
        }
    }

    nonisolated private static func readRepos() -> [ReleasesRepo] {
        var out = ReleaseBoardStore.config().releaseRepos.map { ReleasesRepo(name: $0.name, path: $0.path, isApp: $0.kind == .app, main: $0.main) }
        if let bitbucket = BuildsConfig.current?.bitbucket {
            for r in BuildsConfig.bitbucketRepos(bitbucket, scan: false) where !out.contains(where: { $0.name == r.repo }) {
                let path = r.path.map { ($0 as NSString).expandingTildeInPath }
                out.append(ReleasesRepo(name: r.repo, path: path, isApp: path.map { ReleaseBoardStore.guessKind($0) == .app } ?? false))
            }
        }
        return out
    }

    /// Pipelines: read, but not for a quarter of an hour, is old.
    static func source(_ s: BitbucketSnapshot?, now: Double) -> DKSource {
        guard let s else { return .off(reason: "Bitbucket is not set up.") }
        if let status = s.status {
            if status.isSetup, s.fetchedAt <= 0 { return .off(reason: status.help) }
            return .failed(reason: status.help.isEmpty ? status.text : status.help, lastGood: s.fetchedAt > 0 ? s.fetchedAt : nil)
        }
        if s.fetchedAt <= 0 { return .reading }
        return now - s.fetchedAt > 900 ? .old(at: s.fetchedAt) : .fresh
    }
    /// The app's releases. `at` is the store's last try, good or not; `good` is a good one this page saw.
    static func source(_ s: BoardSource, at: Double, good: Double?, now: Double) -> DKSource {
        let last = at > 0 ? at : nil
        switch s {
        case .idle, .loading: return last.map { now - $0 > 1800 ? .old(at: $0) : .fresh } ?? .reading
        case .ok: return last.map { now - $0 > 1800 ? .old(at: $0) : .fresh } ?? .fresh
        case .needsKey: return .off(reason: "Expo is not set up.")
        case .failed(let why), .signInEnded(let why), .outdated(let why): return .failed(reason: why, lastGood: good)
        }
    }
}
