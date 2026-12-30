import NotchCore
import BoardCore
import DashCore
import Foundation

/// The three places a release goes through.
enum ReleasesPlace: String, CaseIterable, Sendable {
    case dev, stage, production
    var title: String { switch self { case .dev: "Dev"; case .stage: "Stage"; case .production: "Production" } }
    var who: String { switch self { case .dev: "For the team"; case .stage: "For testers"; case .production: "For everyone" } }
    private var words: Set<String> {
        switch self {
        case .dev: ["dev", "develop", "development"]
        case .stage: ["stage", "staging", "preview", "test"]
        case .production: ["prod", "production"]
        }
    }
    static func named(_ word: String) -> ReleasesPlace? { allCases.first { $0.words.contains(word.lowercased()) } }
}

/// What a pipeline's own name says it deploys: "deploy-stage" is the whole backend on Stage, "deploy-search-prod" is
/// one job of it on Production, "Deploy" alone names no place. Nil when the name is not about a deploy.
struct ReleasesDeploy: Equatable, Sendable {
    var place: ReleasesPlace?
    /// The words left over: "search".
    var job: String?

    init?(_ selectorKey: String) {
        guard selectorKey.hasPrefix("custom:") else { return nil }
        let words = selectorKey.dropFirst(7).split { !$0.isLetter && !$0.isNumber }.map { $0.lowercased() }
        guard words.contains("deploy"), !words.contains("destroy"), !words.contains("undeploy") else { return nil }
        let place = words.last(where: { ReleasesPlace.named($0) != nil }).flatMap(ReleasesPlace.named)
        let rest = words.filter { $0 != "deploy" && ReleasesPlace.named($0) == nil }
        self.place = place; job = rest.isEmpty ? nil : rest.joined(separator: " ")
    }
}

/// A repository the page knows: its name for people, and where its code is on this Mac.
struct ReleasesRepo: Equatable, Sendable {
    var name: String
    var path: String?
    var isApp: Bool
    /// The branch the settings name, "origin/main"; nil: the repository's own.
    var main: String?
}

/// Everything the page is made from. The app fills it from its stores (`ReleasesPageModel`), a check by hand.
struct ReleasesInput {
    var now: Double
    var runs: [PipelineRun] = []
    var runsSource: DKSource = .reading
    var builds: [EASBuild] = []
    var submissions: [EASSubmissionInfo] = []
    var submissionsRead = false
    var updates: [EASUpdateGroup] = []
    var channels: [String: String] = [:]
    var appSource: DKSource = .reading
    /// There is an app list to show. A failed read keeps the last one, whose time the store does not always know.
    var hasApp: Bool { appSource.hasData || (!updates.isEmpty && appSource != .reading) }
    /// The release rules' own answer (LaunchRules), never judged again here.
    var gate: [LaunchRules.GateItem] = []
    var target = ""
    /// The app's health without the release row; nil when there is nothing to judge.
    var health: LHue?
    var release: [ReleaseRow] = []
    var repos: [ReleasesRepo] = []
    var changes: [String: ReleasesGit.Answer] = [:]
    var troubles: [ReleasesTrouble] = []
}

struct ReleasesStep: Identifiable, Equatable {
    var id: String
    var tone: DKTone
    var title: String
    var detail: String
    /// Still to do before the release is out.
    var isOpen: Bool
    var button: String?
    var url: URL?
    var link = LinkSource.bitbucket
    /// The end of the detail, left to the hover where there is no room: ", 1 failed".
    var more = ""
    /// The part of its words that says something failed.
    var bad: String? { tone == .failed ? detail + more : more.isEmpty ? nil : String(more.trimmingPrefix(", ")) }
    var help = ""
    /// Its own last line: where to look, or that it goes out with the next release.
    var foot: String?
    /// Where it stands, over the opened one and at the end of its row. One that failed never says only that it is to do.
    var state: String { tone == .failed ? "Failed" : foot ?? (isOpen ? (tone == .working ? "Under way" : "Still to do") : tone == .done ? "Done" : "Not known") }
}

struct ReleasesRow: Identifiable, Equatable {
    var id: String { name }
    var name: String
    var tone: DKTone
    /// "1.2.0", or "commit abc1234" when no version is known; nil: not known at all.
    var version: String?
    var detail: String
    /// Only with a usual time to measure against.
    var fraction: Double?
    var help: String
    var url: URL?
    var link = LinkSource.bitbucket
}

struct ReleasesPanel: Identifiable, Equatable {
    var place: ReleasesPlace
    var version: String
    var rows: [ReleasesRow]
    var id: String { place.rawValue }
}

struct ReleasesChange: Identifiable, Equatable, Sendable {
    enum Kind: String, CaseIterable, Sendable {
        case new, fixed, behind, other
        var title: String { switch self { case .new: "New"; case .fixed: "Fixed"; case .behind: "Behind the scenes"; case .other: "Other" } }
    }
    var id: String
    var title: String
    /// The title as it was written.
    var full: String
    var kind: Kind
    var source: String
    var at: Double
    /// From a pull request; else it was put on the main branch directly.
    var isMerge: Bool
    var hasFailed = false
    /// The newest pipeline of this commit, when it was read.
    var url: URL?
}

struct ReleasesToday: Identifiable, Equatable {
    var id: String
    var tone: DKTone
    var place: String
    var what: String
    var at: Double
    var time: String
    var url: URL?
    var link = LinkSource.bitbucket
}

/// The page's values: words and numbers only, nothing left to work out in a view.
/// A service the releases go through that says on its own status page that it is not well.
struct ReleasesTrouble: Identifiable, Equatable {
    /// "EAS degraded", "Bitbucket outage".
    var id: String
    /// The status page's own description.
    var detail: String

    /// Only of a service that is set up here, and nothing while it is well.
    static func of(_ h: ServiceHealth, eas: Bool, bitbucket: Bool) -> [ReleasesTrouble] {
        var out: [ReleasesTrouble] = []
        if eas, let word = h.eas { out.append(.init(id: "EAS \(word)", detail: h.easDetail ?? "status.expo.dev reports a problem with EAS Build.")) }
        if bitbucket, let word = h.bitbucket { out.append(.init(id: "Bitbucket \(word)", detail: h.bitbucketDetail ?? "bitbucket.status.atlassian.com reports a problem.")) }
        return out
    }
}

struct ReleasesSnapshot: Equatable {
    var label = "Next release"
    var title = ""
    var detail = ""
    var steps: [ReleasesStep] = []
    var panels: [ReleasesPanel] = []
    var changesTitle = ""
    var changes: [ReleasesChange] = []
    /// Which part of the changes is missing, and why.
    var changesNote: String?
    var isReadingChanges = false
    var today: [ReleasesToday] = []
    var appSource = DKSource.reading, runsSource = DKSource.reading
    /// An app list from before, at a time nobody noted.
    var isAppOld = false
    var troubles: [ReleasesTrouble] = []
    var openSteps: Int { steps.filter(\.isOpen).count }
}

// MARK: - Making it

/// What each place's code is compared with, for "What is in".
struct ReleasesRange: Equatable, Sendable {
    var repo: ReleasesRepo
    var source: String
    var from: String
    /// Nil: everything on the main branch.
    var to: String?
}

extension ReleasesInput {
    private static let platforms = [("ios", "iPhone"), ("android", "Android")]
    private func sent(_ platform: String) -> [EASSubmissionInfo] { submissions.filter { $0.platform.lowercased() == platform }.sorted { $0.createdAt > $1.createdAt } }

    /// All four parts of the target are done: built twice and sent twice.
    var isSent: Bool { gate.count >= 4 && gate.prefix(4).allSatisfy { $0.met == true } }

    /// The version both stores have taken: while only one has the next, it is still the one before. Each phone's row has its own.
    var liveVersion: String? {
        let taken = submissions.filter { $0.isFinished && $0.version != nil }
        return Dictionary(grouping: taken, by: \.platform).values.compactMap { $0.max { $0.createdAt < $1.createdAt } }.min { $0.createdAt < $1.createdAt }?.version
    }

    func repo(_ name: String) -> ReleasesRepo? { repos.first { $0.name == name } }

    /// The app's or the server's repository by its name on every page; only while it is not known (or is one of several), what it is.
    private func part(isApp: Bool) -> String {
        let own = repos.filter { $0.isApp == isApp }
        return own.count == 1 ? RepoName.shown(own[0].name) : isApp ? "Mobile app" : "Backend"
    }

    /// Whole-backend deploys to a place, newest first; stopped ones left the place as it was.
    func deploys(_ place: ReleasesPlace) -> [PipelineRun] {
        runs.filter { r in
            guard r.state != .canceled, repo(r.ref.repo)?.isApp != true, let d = ReleasesDeploy(r.selectorKey) else { return false }
            return d.place == place && d.job == nil
        }.sorted { $0.createdAt > $1.createdAt }
    }

    /// The commit the backend runs in production: Bitbucket's own deployment record when it is read, else the newest
    /// deploy that ended well, whichever is later.
    private var liveBackend: (commit: String, at: Double, run: PipelineRun?)? {
        let run = deploys(.production).first { $0.state == .succeeded && $0.commit != nil }
        let row = release.first { $0.kind == .api && $0.tag != nil && $0.deployedAt != nil }
        if let row, let at = row.deployedAt, at >= (run?.completedAt ?? 0), let sha = row.tag?.split(separator: " ").last { return (String(sha), at, run?.commit?.hasPrefix(sha) == true ? run : nil) }
        guard let run, let commit = run.commit else { return nil }
        return (commit, run.completedAt ?? run.createdAt, run)
    }

    /// The version in the headline of the changes: the target until it is sent, then nothing has a name yet.
    private var nextVersion: String? { isSent || target.isEmpty ? nil : target }

    var ranges: [ReleasesRange] {
        var out: [ReleasesRange] = []
        if let app = repos.first(where: { $0.isApp && $0.path != nil }), hasApp {
            let ok = builds.filter { $0.state == .succeeded && $0.commit != nil }.sorted { $0.createdAt > $1.createdAt }
            // What people have now: the newest build a store took, or a later production update.
            let live = ok.first { $0.appVersion == liveVersion && liveVersion != nil }.map { ($0.commit ?? "", $0.createdAt) }
            let update = ProductionUpdates.list(updates, channels: channels).first { $0.commit != nil }.map { ($0.commit ?? "", $0.createdAt) }
            let next = nextVersion.flatMap { v in ok.first { $0.appVersion == v } }
            if let from = [live, update].compactMap({ $0 }).max(by: { $0.1 < $1.1 }) { out.append(ReleasesRange(repo: app, source: RepoName.shown(app.name), from: from.0, to: next?.commit)) }
        }
        if let now = liveBackend, let name = deploys(.production).first?.ref.repo ?? release.first(where: { $0.kind == .api })?.repo, let r = repo(name), r.path != nil {
            out.append(ReleasesRange(repo: r, source: RepoName.shown(name), from: now.commit, to: nil))
        }
        return out
    }

    /// Takes the history's answers that still fit: after a deploy, the list from the commit before it is not what is left.
    mutating func take(_ answers: [String: ReleasesGit.Answer], for asked: [ReleasesRange]) {
        let now = ranges
        changes = answers.filter { name, _ in asked.first { $0.repo.name == name } == now.first { $0.repo.name == name } }
    }

    func snapshot() -> ReleasesSnapshot {
        var s = ReleasesSnapshot(appSource: appSource, runsSource: runsSource, isAppOld: hasApp && !appSource.hasData, troubles: troubles)
        s.steps = steps()
        s.panels = ReleasesPlace.allCases.map(panel)
        s.today = today()
        headline(&s)
        changes(&s)
        return s
    }

    // MARK: The sentence

    private func headline(_ s: inout ReleasesSnapshot) {
        let open = s.openSteps
        let version = target.isEmpty ? "The next version" : target
        if gate.isEmpty {
            switch appSource {
            case .off: s.title = "The app is not set up"; s.detail = "Its builds and store uploads are not read."
            case .reading: s.title = "Reading the release"; s.detail = "Builds and store uploads come first."
            case .failed: s.title = "The release is not read"; s.detail = "Its builds could not be loaded."
            default: s.title = "No production build read"; s.detail = "The next version shows here once one is built."
            }
            return
        }
        let unread = gate.prefix(4).contains { $0.met == nil }
        if isSent {
            s.label = "Latest release"
            s.title = "\(version) is with both stores"
        } else if let stores = onTheWay, open == 1 {
            s.title = "\(version) is on its way to \(stores)"
        } else if open > 0 { s.title = "\(version) needs \(open) more \(open == 1 ? "step" : "steps")" }
        else { s.title = unread ? "\(version) is built" : "\(version) is almost out" }
        var parts: [String] = []
        if let live = liveVersion {
            let healthy = health == .ok ? "healthy" : nil
            // Sent is what the stores' records say; whether people have it yet is not in them.
            if isSent, let at = submissions.filter({ $0.isFinished && $0.version == live }).map(\.createdAt).max() { parts.append("Sent \(ReleasesTime.day(at, now: now))" + (healthy == nil ? "." : " and healthy.")) }
            else { parts.append("Version \(live) is out" + (healthy == nil ? "." : " and healthy.")) }
        } else if !submissionsRead { parts.append("The store uploads are not read.") }
        if isSent, let first = s.steps.first(where: \.isOpen) { parts.append("\(first.title): \(first.detail.prefix(1).lowercased() + first.detail.dropFirst()).") }
        switch health {
        case .bad: parts.append("The app has problems.")
        case .warn: parts.append("The app's health needs a look.")
        default: break
        }
        s.detail = parts.joined(separator: " ")
    }

    /// The stores an upload is going to, when that is all their part still needs.
    private var onTheWay: String? {
        let open = zip(gate.dropFirst(2).prefix(2), ["the App Store", "Google Play"]).filter { $0.0.met != true }
        guard !open.isEmpty, open.allSatisfy(\.0.isUnderWay) else { return nil }
        return open.count == 2 ? "both stores" : open[0].1
    }

    // MARK: The steps

    private func steps() -> [ReleasesStep] {
        var out: [ReleasesStep] = []
        if !gate.isEmpty {
            out.append(contentsOf: [buildStep(), uploadStep()])
            // The rule's own check, shown only when it says no.
            if gate.count > 4, gate[4].met == false { out.append(ReleasesStep(id: "commit", tone: .idle, title: "Needed change", detail: "Not in the build", isOpen: true)) }
        }
        for place in [ReleasesPlace.stage, .production, .dev] {
            // Production's run can be too old to be in the list, while Bitbucket's own record still says what is there.
            let r = deploys(place).first, kept = r == nil && place == .production ? liveBackend?.at : nil
            guard let state = r?.state ?? kept.map({ _ in .succeeded }), let start = r?.createdAt ?? kept else { continue }
            let end = r?.completedAt ?? start
            var step = ReleasesStep(id: "deploy-\(place.rawValue)", tone: .done, title: "Deploy to \(place.title.lowercased())", detail: "", isOpen: false, url: r?.url)
            switch state {
            case .failed: step.tone = .failed; step.isOpen = true; step.button = "Open the log"; step.detail = "Failed \(AgentsWords.ago(now - end))"
            case .running: step.tone = .working; step.isOpen = true; step.button = "Open"; step.detail = "Running, \(AgentsWords.length(now - start))"
            case .queued: step.tone = .working; step.isOpen = true; step.button = "Open"; step.detail = "Waiting to start"
            case .paused: step.tone = .waiting; step.isOpen = true; step.button = "Open"; step.detail = ReleasesWords.wait(r?.wait)
            default:
                step.detail = ReleasesTime.full(end, now: now)
                if place == .production { production(&step, end) }
            }
            out.append(step)
        }
        func rank(_ s: ReleasesStep) -> Int { s.tone == .failed ? 0 : s.tone == .waiting ? 1 : s.tone == .working ? 2 : s.isOpen ? 3 : s.tone == .idle ? 4 : 5 }
        return out.enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map(\.element)
    }

    /// A production deploy that ended well is done only when the changes after it were read and there are none. The
    /// numbers are those of "What is in": merged ones go out, one whose pipeline failed is named apart.
    private func production(_ step: inout ReleasesStep, _ end: Double) {
        guard let r = ranges.first(where: { !$0.repo.isApp }), case .known(let c)? = changes[r.repo.name] else {
            step.tone = .idle; step.detail = "Last deploy \(ReleasesTime.inline(end, now: now))"
            step.help = "What is merged since then is not read, so it is not known whether anything is left to go out."
            return
        }
        guard !c.isEmpty else { return }
        let bad = c.filter { hasFailed($0, in: r.repo.name) }.count, good = c.count - bad, plus = c.count >= ReleasesGit.most ? "+" : ""
        step.tone = .idle; step.isOpen = !isSent; step.foot = isSent ? "For the next release" : nil
        if good > 0 {
            step.detail = "\(good)\(plus) \(good == 1 ? "change" : "changes") to go out"
            step.more = bad > 0 ? ", \(bad) failed" : ""
        } else { step.detail = bad == 1 ? "1 change, pipeline failed" : "\(bad)\(plus) changes, all failed" }
        step.help = "Merged after the last deploy, \(ReleasesTime.inline(end, now: now))." + (bad > 0 ? " The pipeline of \(bad) \(bad == 1 ? "change" : "changes") failed." : "")
    }

    /// The newest run of exactly this commit, when its pipeline was read.
    private func newest(_ c: ReleasesGit.Commit, in repo: String) -> PipelineRun? {
        runs.filter { $0.ref.repo == repo && $0.commit.map { !$0.isEmpty && (c.sha.hasPrefix($0) || $0.hasPrefix(c.sha)) } == true }.max { $0.createdAt < $1.createdAt }
    }
    private func hasFailed(_ c: ReleasesGit.Commit, in repo: String) -> Bool { newest(c, in: repo)?.state == .failed }

    private func buildStep() -> ReleasesStep {
        let missing = zip(gate.prefix(2), Self.platforms).filter { $0.0.met != true }.map(\.1)
        var step = ReleasesStep(id: "builds", tone: .done, title: "Native app builds", detail: "", isOpen: !missing.isEmpty, link: .expo)
        step.help = "The app as the stores get it. An update to Dev or Stage is sent on its own, without a new build."
        guard !missing.isEmpty else {
            let at = builds.filter { $0.appVersion == target && $0.state == .succeeded }.map { $0.completedAt ?? $0.createdAt }.max()
            step.detail = at.map { "Built \(ReleasesTime.day($0, now: now))" } ?? "Both built"
            return step
        }
        for (key, name) in missing {
            guard let b = builds.filter({ $0.platform == key }).max(by: { $0.createdAt < $1.createdAt }) else { continue }
            if b.state.isActive { step.tone = .working; step.detail = b.state == .running ? "Building \(name), \(AgentsWords.length(now - b.createdAt))" : "\(name) waits to build"; step.button = "Open"; step.url = b.url; return step }
            if b.state == .failed { step.tone = .failed; step.detail = "\(name) failed \(AgentsWords.ago(now - (b.completedAt ?? b.createdAt)))"; step.button = "Open the log"; step.url = b.url; return step }
        }
        step.tone = .idle
        step.detail = missing.count == 2 ? "None built yet" : "\(missing[0].1) is missing"
        return step
    }

    private func uploadStep() -> ReleasesStep {
        let parts = Array(zip(gate.dropFirst(2).prefix(2), [("ios", "App Store"), ("android", "Google Play")]))
        let open = parts.filter { $0.0.met != true }
        var step = ReleasesStep(id: "uploads", tone: .done, title: "Store upload", detail: "", isOpen: open.contains { $0.0.met == false }, link: .expo)
        guard !open.isEmpty else {
            let at = submissions.filter { $0.isFinished && $0.version == target }.map(\.createdAt).max()
            step.detail = at.map { "Sent \(ReleasesTime.day($0, now: now))" } ?? "Sent to both stores"
            return step
        }
        step.tone = .idle
        if let bad = open.first(where: { $0.0.detail == "failed" }) { step.tone = .failed; step.detail = "\(bad.1.1) upload failed"; step.foot = "Look in \(bad.1.0 == "ios" ? "App Store Connect" : "Play Console")" }
        else if let going = open.first(where: { $0.0.detail == "sending" }) { step.tone = .working; step.detail = "Sending to \(going.1.1)" }
        else if !step.isOpen { step.detail = "Not read" }
        else { let no = open.filter { $0.0.met == false }; step.detail = no.count == 2 ? "Not sent yet" : "Not sent to \(no[0].1.1)" }
        return step
    }

    // MARK: The places

    private func panel(_ place: ReleasesPlace) -> ReleasesPanel {
        let backend = backendRow(place)
        let apps = Self.platforms.map { place == .production ? liveRow($0.0, name: $0.1 + " app") : updateRow(place, $0.0, name: $0.1 + " app") }
        var version = place == .production ? liveVersion : apps.compactMap(\.version).first { !$0.hasPrefix("commit") }
        version = version ?? backend.version ?? apps.compactMap(\.version).first
        // Only what is really on its way: an app's version is there already while the backend deploys.
        if let v = version, v == backend.version, backend.tone == .working { version = v + " arriving" }
        let none = [appSource, runsSource].contains(.reading) ? "Reading" : "Not known"
        return ReleasesPanel(place: place, version: version ?? none, rows: [backend] + apps)
    }

    private func missing(_ source: DKSource, _ none: String) -> String {
        switch source {
        case .reading: "Reading"
        case .off: "Not set up"
        case .failed(_, nil): source == appSource && hasApp ? none : "Not loaded"
        default: none
        }
    }

    private func backendRow(_ place: ReleasesPlace) -> ReleasesRow {
        var row = ReleasesRow(name: "Backend", tone: .idle, detail: "", help: "")
        let all = deploys(place), last = all.first { $0.state == .succeeded }
        let live = place == .production ? liveBackend : last.map { ($0.commit ?? "", $0.completedAt ?? $0.createdAt, Optional($0)) }
        row.version = live.flatMap { ReleasesWords.commit($0.commit) }
        row.url = live?.run?.url
        let now = now
        if let live { row.tone = .done; row.detail = ReleasesTime.full(live.at, now: now); row.help = "Deployed \(ReleasesTime.inline(live.at, now: now)). The pipeline gives a commit, not a version." }
        else { row.detail = missing(runsSource, "No deploy read"); row.help = "There is no finished deploy to this place among the pipeline runs the app has read." }
        guard let newest = all.first, newest.state != .succeeded, newest.createdAt > (live?.at ?? 0) else { return row }
        row.url = newest.url
        switch newest.state {
        case .failed: row.tone = .failed; row.detail = "Failed \(AgentsWords.ago(now - (newest.completedAt ?? newest.createdAt)))"; row.help = "The newest deploy failed\(newest.failedStep.map { " at \($0.name)" } ?? ""). " + (row.version.map { "\($0.prefix(1).uppercased() + $0.dropFirst()) is still there." } ?? "")
        case .paused: row.tone = .waiting; row.detail = ReleasesWords.wait(newest.wait); row.help = newest.wait?.detail ?? row.detail
        case .queued: row.tone = .working; row.version = ReleasesWords.commit(newest.commit) ?? row.version; row.detail = "Waiting to start"; row.help = "The deploy is in the queue."
        default:
            let spent = now - newest.createdAt
            row.tone = .working; row.version = ReleasesWords.commit(newest.commit) ?? row.version
            row.detail = "Deploying, \(AgentsWords.length(spent))"
            row.help = "Now: \(newest.runningStep?.name ?? "starting")."
            // Past its usual time a bar would only stand full: then the time alone.
            if let usual = newest.usualDuration, usual > 0 { row.help += " It usually takes \(AgentsWords.length(usual))."; if spent < usual { row.fraction = spent / usual } }
        }
        return row
    }

    /// Dev and Stage: only production builds are read, so an app's row there is the newest update sent to the place.
    private func updateRow(_ place: ReleasesPlace, _ platform: String, name: String) -> ReleasesRow {
        var row = ReleasesRow(name: name, tone: .idle, detail: missing(appSource, "Not read"), help: "Builds for this place are not read, only production builds and updates. No update for it was found.", link: .expo)
        let names = Set(channels.filter { ReleasesPlace.named($0.key) == place }.map(\.value))
        guard hasApp, let u = updates.filter({ (names.contains($0.branch) || (channels.isEmpty && ReleasesPlace.named($0.branch) == place)) && $0.platforms.contains(platform) }).max(by: { $0.createdAt < $1.createdAt }) else { return row }
        row.tone = .done
        row.version = ReleasesWords.version(u.runtimeVersion) ?? ReleasesWords.commit(u.commit)
        row.detail = "Update, \(ReleasesTime.day(u.createdAt, now: now))"
        row.help = "The newest update sent to this place\(u.message.isEmpty ? "" : ": \(u.message)"). Its builds are not read."
        return row
    }

    private func liveRow(_ platform: String, name: String) -> ReleasesRow {
        let store = platform == "ios" ? "App Store" : "Google Play"
        var row = ReleasesRow(name: name, tone: .idle, detail: missing(appSource, submissionsRead ? "Nothing sent yet" : "Not read"), help: "No finished upload to \(store) was read.", link: .expo)
        guard hasApp else { return row }
        let all = sent(platform)
        if let last = all.first(where: \.isFinished) {
            row.tone = .done; row.version = last.version ?? last.buildNumber.map { "build \($0)" }
            row.detail = "Sent \(ReleasesTime.day(last.createdAt, now: now))"
            row.help = "\(last.buildNumber.map { "Build \($0) was" } ?? "It was") sent to \(store) \(ReleasesTime.inline(last.createdAt, now: now)). The store's own review and rollout are not read."
        }
        let since = all.first(where: \.isFinished)?.createdAt ?? 0
        if let b = builds.filter({ $0.platform == platform && $0.state.isActive }).max(by: { $0.createdAt < $1.createdAt }) {
            let spent = now - b.createdAt, v = b.appVersion ?? "a build"
            row.tone = .working; row.url = b.url
            row.detail = b.state == .running ? "Building\(b.appVersion.map { " " + $0 } ?? ""), \(AgentsWords.length(spent))" : "Waiting to build"
            row.help = "\(v) is being built." + (row.version.map { " \($0) is what the store has." } ?? "")
            if b.state == .running, let usual = b.usualDuration, usual > 0 { row.help += " It usually takes \(AgentsWords.length(usual))."; if spent < usual { row.fraction = spent / usual } }
        } else if let s = all.first, !s.isFinished, s.createdAt > since, s.status.uppercased() != "CANCELED" {
            let v = s.version ?? "A build"
            if s.status.uppercased() == "ERRORED" { /* The version people have is still there: the red is on the step. */ row.tone = .idle; row.detail = "\(v) not sent"; row.help = s.error ?? "\(store) refused it." }
            else { row.tone = .working; row.detail = "\(v) is sending"; row.help = "\(v) is on its way to \(store)." }
        }
        return row
    }

    // MARK: What is in it

    private func changes(_ s: inout ReleasesSnapshot) {
        s.changesTitle = nextVersion.map { "What is in \($0)" } ?? (isSent ? "Waiting for the next release" : "What is in the next release")
        var out: [ReleasesChange] = [], notes: [String] = []
        let wanted = ranges
        for r in wanted {
            switch changes[r.repo.name] {
            case nil: s.isReadingChanges = true
            case .unread(let why): notes.append("\(r.source): \(why)")
            case .known(let commits):
                out += commits.map { c in
                    var change = ReleasesWords.change(c, source: r.source)
                    let run = newest(c, in: r.repo.name)
                    change.hasFailed = run?.state == .failed; change.url = run?.url
                    return change
                }
            }
        }
        for (isApp, name, source) in [(true, part(isApp: true), appSource), (false, part(isApp: false), runsSource)] where !wanted.contains(where: { $0.repo.isApp == isApp }) {
            if source == .reading { s.isReadingChanges = true }
            else if case .off = source { notes.append("\(name): not set up") }
            else { notes.append("\(name): " + (repos.contains { $0.isApp == isApp && $0.path != nil } ? "what production has is not known" : "its code is not on this Mac")) }
        }
        s.changes = out.sorted { ($0.hasFailed ? 0 : 1, -$0.at) < ($1.hasFailed ? 0 : 1, -$1.at) }
        s.changesNote = notes.isEmpty ? nil : notes.joined(separator: ". ")
    }

    // MARK: Today

    private func today() -> [ReleasesToday] {
        let midnight = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: now)).timeIntervalSince1970
        var out: [ReleasesToday] = []
        for r in runs {
            guard let d = ReleasesDeploy(r.selectorKey), max(r.completedAt ?? 0, r.createdAt) >= midnight || r.state.isActive else { continue }
            let source = RepoName.shown(r.ref.repo), isApp = repo(r.ref.repo)?.isApp == true
            let what = [d.job.map { $0.prefix(1).uppercased() + $0.dropFirst() } ?? source, isApp ? "deploy" : ReleasesWords.commit(r.commit)].compactMap { $0 }.joined(separator: " ")
            var row = ReleasesToday(id: "run-\(r.id)", tone: .done, place: d.place?.title ?? "Other", what: what, at: r.completedAt ?? r.createdAt, time: "", url: r.url)
            switch r.state {
            case .running, .queued: row.tone = .working; row.time = r.state == .running ? "Now" : "Next"; row.at = .greatestFiniteMagnitude
            case .paused: row.tone = .waiting; row.time = "Waiting"; row.at = r.createdAt
            case .failed: row.tone = .failed; row.time = "Failed, " + ReleasesTime.clock(row.at)
            case .canceled: row.tone = .idle; row.time = "Stopped, " + ReleasesTime.clock(row.at)
            case .succeeded: row.time = ReleasesTime.clock(row.at)
            }
            out.append(row)
        }
        for u in updates where u.createdAt >= midnight {
            let channel = channels.first { $0.value == u.branch }?.key ?? u.branch
            out.append(ReleasesToday(id: "update-\(u.group)", tone: .done, place: ReleasesPlace.named(channel)?.title ?? "Other", what: part(isApp: true) + (u.isRollback ? " rolled back" : " update"), at: u.createdAt, time: ReleasesTime.clock(u.createdAt), link: .expo))
        }
        for s in submissions where s.createdAt >= midnight && s.isFinished {
            let app = s.platform.lowercased() == "ios" ? "iPhone app" : "Android app"
            out.append(ReleasesToday(id: "sent-\(s.id)", tone: .done, place: "Production", what: [app, s.version].compactMap { $0 }.joined(separator: " "), at: s.createdAt, time: ReleasesTime.clock(s.createdAt), link: .expo))
        }
        return out.sorted { $0.at > $1.at }
    }
}

// MARK: - Words

enum ReleasesWords {
    /// "commit abc1234". The word is always there: a commit must not look like a version.
    static func commit(_ sha: String?) -> String? {
        guard let sha, sha.count >= 7 else { return nil }
        return "commit \(sha.prefix(7))"
    }
    /// "1.2.0" when that is what the text is; a runtime can also be a long fingerprint, which says nothing.
    static func version(_ text: String?) -> String? {
        guard let text, text.range(of: #"^\d+(\.\d+){1,3}$"#, options: .regularExpression) != nil else { return nil }
        return text
    }
    static func wait(_ w: PipelineWait?) -> String {
        switch w {
        case .deploymentLock: "Waiting for another deploy"
        default: "Waiting for a click"
        }
    }

    private static let behind: Set<String> = ["chore", "refactor", "test", "tests", "ci", "build", "docs", "doc", "perf", "style", "revert"]

    /// One change from its title. The kind comes only from what the title says; a title that does not say is "Other".
    static func change(_ c: ReleasesGit.Commit, source: String) -> ReleasesChange {
        let full = c.title.trimmingCharacters(in: .whitespacesAndNewlines)
        var text = full, kind: ReleasesChange.Kind?
        if let head = full.range(of: #"^[A-Za-z]+(\([^)]*\))?!?:\s*"#, options: .regularExpression) {
            let type = full[head].prefix { $0.isLetter }.lowercased()
            kind = ["feat", "feature"].contains(type) ? .new : ["fix", "hotfix", "bugfix"].contains(type) ? .fixed : behind.contains(type) ? .behind : nil
            if kind != nil { text = String(full[head.upperBound...]) }
        } else if let branch = c.branch {
            // No title of its own: the branch is all it says.
            let parts = branch.split(separator: "/", maxSplits: 1).map(String.init)
            if parts.count == 2 {
                kind = ["feat", "feature"].contains(parts[0]) ? .new : ["fix", "hotfix", "bugfix"].contains(parts[0]) ? .fixed : behind.contains(parts[0]) ? .behind : nil
            }
            text = (parts.last ?? branch).replacingOccurrences(of: "[-_/]+", with: " ", options: .regularExpression)
        }
        if kind == nil {
            switch text.prefix(while: { $0.isLetter }).lowercased() {
            case "add", "adds", "added", "new", "introduce", "introduces": kind = .new
            case "fix", "fixes", "fixed", "correct", "corrects": kind = .fixed
            case "bump", "bumps", "refactor", "upgrade", "cleanup", "rename": kind = .behind
            default: kind = .other
            }
        }
        // The ticket is on hover, in the full title.
        text = text.replacingOccurrences(of: #"\s*\(([A-Z]{2,}-\d+[^)]*)\)\s*$"#, with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        if text.isEmpty { text = full }
        return ReleasesChange(id: "\(source)-\(c.sha)", title: text.prefix(1).uppercased() + text.dropFirst(), full: full, kind: kind ?? .other, source: source, at: c.at, isMerge: c.isMerge)
    }
}

enum ReleasesTime {
    private static func date(_ t: Double) -> Date { Date(timeIntervalSince1970: t) }
    static func clock(_ t: Double) -> String { ClockTime.at(t) }
    private static func days(_ t: Double, _ now: Double) -> Int {
        let c = Calendar.current
        return c.dateComponents([.day], from: c.startOfDay(for: date(t)), to: c.startOfDay(for: date(now))).day ?? 0
    }
    /// "today", "yesterday", "Thursday", then "12 Dec".
    static func day(_ t: Double, now: Double) -> String {
        switch days(t, now) {
        case ...0: "today"
        case 1: "yesterday"
        case 2...6: date(t).formatted(.dateTime.weekday(.wide))
        default: date(t).formatted(.dateTime.day().month(.abbreviated))
        }
    }
    /// "Today, 10:50 AM", "Thursday", "12 Dec".
    static func full(_ t: Double, now: Double) -> String {
        let d = day(t, now: now)
        return days(t, now) <= 1 ? d.prefix(1).uppercased() + d.dropFirst() + ", " + clock(t) : d
    }
    /// The same inside a sentence: "today, 10:50 AM", "Thursday".
    static func inline(_ t: Double, now: Double) -> String { days(t, now) <= 1 ? day(t, now: now) + ", " + clock(t) : day(t, now: now) }
}
