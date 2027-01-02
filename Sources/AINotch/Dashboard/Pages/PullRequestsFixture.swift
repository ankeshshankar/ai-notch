import DashCore
import Foundation
import ReviewCore

/// Made-up pull requests for the pictures and the checks. They go through `WorkCounts` and `PullRequestsData.make` like
/// the real ones, so a picture also shows the counting.
@MainActor
enum PullRequestsFixture {
    static let names = ["normal", "empty", "many", "long", "one", "reading", "failed", "old", "off", "files", "unread", "twelve", "sixty", "calm", "muted"]

    static func pr(_ id: Int, _ title: String, _ repo: String, mine: Bool, openedHours: Double, approved: Int = 0, of: Int = 2, build: BuildState? = .succeeded, step: Bool = false,
                   answer: PRReview = .none, changes: Bool = false, draft: Bool = false, comments: Int = 0, now: Double) -> PullRequest {
        let people = ["Sam Roe", "Kim Lee", "Alex Doe", "Pat Fox"]
        let reviewers = (0..<of).map { i in
            PRParticipant(person: PRPerson(uuid: "{r\(i)}", name: people[i % 4]), review: i < approved ? .approved : changes && i == approved ? .changesRequested : .none, isReviewer: true)
        }
        let ref = PullRequestRef(workspace: "acme", repo: repo, id: id), at = now - openedHours * 3600
        var p = PullRequest(ref: ref, title: title, isDraft: draft, author: PRPerson(uuid: "{a}", name: mine ? "Me" : "Alex Doe"), source: "feature/\(id)", destination: "main", role: mine ? .mine : .reviewing,
                            participants: reviewers, myReview: answer, taskCount: 0, commentCount: comments, updatedOn: "u\(id)", updatedAt: at, url: URL(string: "https://bitbucket.org/acme/\(repo)/pull-requests/\(id)"))
        p.openedAt = at
        p.head = "c\(id)"
        p.newComments = comments
        p.build = build.map { PRBuild(state: $0, key: "k\(id)", pipeline: step ? PipelineRef(workspace: "acme", repo: repo, number: id) : nil, url: URL(string: "https://bitbucket.org/acme/\(repo)/pipelines/results/\(id)")) }
        return p
    }

    static func record(_ pr: PullRequest, _ phase: ReviewPhase = .done, comments: Int = 0) -> ReviewRecord {
        var r = ReviewRecord(key: pr.id, head: pr.head ?? "", phase: phase, auto: true, queuedAt: 0)
        r.findings = ReviewFindings(shouldFix: comments)
        return r
    }

    static func state(_ name: String, query: String = "", now: Double = Date().timeIntervalSince1970) -> PullRequestsState {
        let app = "mobile-app", api = "backend"
        // Mid-day times for the merged list, whatever the hour is now.
        let day = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: now)).timeIntervalSince1970
        func merge(_ id: Int, _ t: String, _ r: String, _ h: Double) -> PullRequestMerge { PullRequestMerge(id: "acme/\(r)#\(id)", title: t, repo: r, at: day + h * 3600, url: URL(string: "https://bitbucket.org/acme/\(r)/pull-requests/\(id)")) }
        let review = [pr(201, "Visitor photo upload", app, mine: false, openedHours: 5.2, now: now), pr(202, "Retry failed payments", api, mine: false, openedHours: 2.1, now: now)]
        var prs = review + [
            pr(101, "Parcel reminders", api, mine: true, openedHours: 0.2, build: .failed, step: true, now: now),
            pr(102, "Parcel photo viewer", app, mine: true, openedHours: 26, approved: 1, now: now), pr(103, "Booking slot limits", api, mine: true, openedHours: 30, now: now),
            pr(104, "Faster member search", api, mine: true, openedHours: 52, build: .running, now: now), pr(105, "Clean up old logs", api, mine: true, openedHours: 98, of: 1, comments: 2, now: now),
            pr(203, "New empty screens", app, mine: false, openedHours: 75, answer: .changesRequested, now: now)]
        for i in 0..<4 { prs.append(pr(210 + i, ["Move the guard list to pages", "Older token refresh", "Try a new map", "Split the notice service"][i], i % 2 == 0 ? api : app, mine: false, openedHours: 24 * Double(36 + i * 9), now: now)) }
        prs += [pr(214, "Shorter splash screen", app, mine: false, openedHours: 24 * 40, build: .failed, now: now), pr(215, "Night theme for passes", app, mine: false, openedHours: 24 * 33, build: .failed, now: now)]
        var work = [PullRequestWork(title: "Search in the visitor list", repo: "acme/\(app)", branch: "feature/visitor-search", changed: 5, ahead: 1, startedAt: now - 60),
                    PullRequestWork(title: "Parcel search", repo: "acme/\(api)", branch: "feature/parcel-search", changed: 8, ahead: 0, startedAt: now - 120),
                    PullRequestWork(title: "Guest pass sharing", repo: "acme/\(app)", branch: "feature/guest-pass", changed: 4, ahead: 2, startedAt: now - 180)]
        var changes: [String: PullRequestsReader.Change] = [
            PullRequestsReader.key(review[0]): .ready(PullRequestChange(files: 14, added: 420, removed: 96, biggest: "CameraScreen.tsx, +182 lines", biggestPath: "src/camera/CameraScreen.tsx", summary: "Lets a guard add a photo when a visitor arrives.")),
            PullRequestsReader.key(review[1]): .ready(PullRequestChange(files: 9, added: 188, removed: 41, biggest: "paymentRetry.ts, +96 lines", biggestPath: "src/payments/paymentRetry.ts", summary: "Tries a failed payment again, up to three times.")),
            PullRequestsReader.key(prs[2]): .ready(PullRequestChange(files: 6, added: 112, removed: 18, biggest: "parcelReminders.ts, +74 lines", biggestPath: "src/parcels/parcelReminders.ts", summary: "Reminds a resident about a parcel that waits for two days."))]
        var reviews: [String: (record: ReviewRecord, outdated: Bool)] = [review[0].id: (record(review[0], comments: 2), false), review[1].id: (record(review[1]), false)]
        var merged = [merge(301, "Gate names on passes", app, 12.34), merge(302, "Push message rules", api, 10.52), merge(303, "Faster login check", api, 8.67)]
        var source = DKSource.fresh, mergedSource = DKSource.fresh

        switch name {
        case "empty": prs = []; work = []; merged = []; changes = [:]; reviews = [:]
        case "one": prs = [review[0], prs[3]]; work = [work[0]]; merged = [merged[0]]
        case "many":
            prs = (0..<100).map { i in pr(1000 + i, "Change number \(i + 1) of the hundred", i % 3 == 0 ? api : app, mine: false, openedHours: Double(i + 1), now: now) }
                + (0..<100).map { i in pr(2000 + i, "My change number \(i + 1)", i % 2 == 0 ? api : app, mine: true, openedHours: Double(i + 1), approved: i % 3, build: i < 6 ? .failed : .succeeded, now: now) }
            work = (0..<40).map { i in PullRequestWork(title: "Agent work number \(i + 1)", repo: "acme/\(app)", branch: "feature/w\(i)", changed: i, ahead: 1, startedAt: now - Double(i)) }
            merged = (0..<40).map { i in merge(400 + i, "Merged change number \(i + 1)", api, 12 - Double(i) * 0.1) }
        case "twelve", "sixty":
            // As many as on a full and on a very full day.
            let what = ["Visitor photo upload", "Retry failed payments", "Shorter splash screen", "Parcel reminders", "Booking slot limits", "Night theme for passes", "Faster member search", "Clean up old logs", "Gate names on passes", "New map tiles", "Guest list by tower", "Print the gate report"]
            let n = name == "twelve" ? 12 : 60, bad = name == "twelve" ? 2 : 5, toReview = name == "twelve" ? 4 : 18
            prs = (0..<n).map { i in
                pr(600 + i, what[i % 12] + (i < 12 ? "" : ", part \(i / 12 + 1)"), i % 3 == 0 ? app : api, mine: i < bad || i >= bad + toReview, openedHours: Double(i * 5 + 1), approved: i >= bad + toReview ? i % 2 : 0, build: i < bad ? .failed : i % 6 == 5 && i >= bad + toReview ? .running : .succeeded, step: i < bad, now: now)
            }
            work = (0..<(name == "twelve" ? 2 : 7)).map { i in PullRequestWork(title: ["Search in the visitor list", "Parcel search", "Guest pass sharing", "Tower filters", "Lift notices", "Quiet hours", "Pool booking"][i], repo: "acme/\(app)", branch: "feature/w\(i)", changed: 3 + i, ahead: i % 2, startedAt: now - Double(i * 60)) }
            merged = (0..<(name == "twelve" ? 4 : 14)).map { i in merge(700 + i, what[(i + 5) % 12], i % 2 == 0 ? app : api, 17 - Double(i) * 0.7) }
        case "calm": prs = prs.filter { $0.role == .mine && $0.build?.state != .failed }
        case "long":
            let t = "Show the visitor photo, the vehicle number and the expected time of arrival on the guard tablet when the network connection is slow or missing"
            prs = [pr(501, t, "customer-notifications-service", mine: true, openedHours: 3, build: .failed, now: now), pr(502, t, "customer-notifications-service", mine: false, openedHours: 700, of: 12, now: now),
                   pr(503, "PleaseDoNotEverSplitThisSingleVeryLongPullRequestTitleWithoutAnySpacesInIt", app, mine: false, openedHours: 3, now: now), pr(504, t, "customer-notifications-service", mine: true, openedHours: 700, approved: 3, of: 12, build: .running, comments: 23, now: now)]
            work = [PullRequestWork(title: t, repo: "acme/customer-notifications-service", branch: "feature/long", changed: 1240, ahead: 1, startedAt: now)]
            merged = [merge(505, t, "customer-notifications-service", 9.2)]
            changes[PullRequestsReader.key(prs[1])] = .ready(PullRequestChange(files: 300, more: true, added: 124_201, removed: 98_022, biggest: "ExpectedVisitorsNotificationSettingsScreen.tsx, +12034 lines", biggestPath: "src/x/ExpectedVisitorsNotificationSettingsScreen.tsx", summary: t + ", with every earlier rule kept as it was before."))
        case "reading": source = .reading; mergedSource = .reading; prs = []; merged = []; work = []
        case "failed": source = .failed(reason: "Bitbucket did not answer (HTTP 502)", lastGood: now - 2400); mergedSource = .failed(reason: "Bitbucket did not answer (HTTP 502)", lastGood: nil); merged = []
        case "unread": source = .failed(reason: "Bitbucket did not answer (HTTP 502)", lastGood: nil); mergedSource = .failed(reason: "HTTP 502", lastGood: nil); prs = []; merged = []; work = []
        case "old": source = .old(at: now - 7200); mergedSource = .old(at: now - 7200)
        case "off": source = .off(reason: "Add your Bitbucket workspace in Setup, under Builds."); mergedSource = .off(reason: "Add your Bitbucket workspace in Setup."); prs = []; merged = []; work = []
        case "files":
            // Nothing read about the first one yet, the second one could not be read, and no AI review was run.
            changes = [PullRequestsReader.key(review[1]): .failed(at: now, why: "No connection")]; reviews = [:]
            prs += [pr(106, "Print the gate report", api, mine: true, openedHours: 9, approved: 2, now: now), pr(107, "Try voice notes", app, mine: true, openedHours: 9, draft: true, now: now), pr(204, "New map tiles", app, mine: false, openedHours: 9, answer: .approved, now: now)]
        default: break
        }
        // My own pull request with every approval and green tests waits for me to merge it.
        let input = PullRequestsData.Input(prs: prs, counts: .make(sessions: [], pullRequests: prs.map(WorkPullRequest.init), runs: [], issues: [], now: now), runs: name == "normal" ? ["acme/backend#101": PullRequestRun(url: URL(string: "https://bitbucket.org/acme/backend/pipelines/results/101"), step: "Unit tests")] : [:],
                                           reviews: reviews, work: work, query: query, now: now)
        return PullRequestsState(data: .make(input), source: source, changes: changes, merged: PullRequestsState.today(merged, [], query: query, now: day + 86_000), mergedSource: mergedSource, query: query, readAt: now - 60, now: now,
                                 // One of each kind of row, and every one with a long title.
                                 muted: Set(prs.filter { name == "long" || name == "muted" && [101, 201, 105].contains($0.ref.id) }.map(\.id)))
    }
}
