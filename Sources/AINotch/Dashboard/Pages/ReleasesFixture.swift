import BoardCore
import DashCore
import SwiftUI

/// Made-up releases for pictures and checks, through the same rules as the real ones: only the input is invented.
enum ReleasesSample {
    static func at(_ day: Int, _ hour: Int, _ minute: Int) -> Double {
        let c = Calendar.current, base = c.date(byAdding: .day, value: day, to: c.startOfDay(for: Date())) ?? Date()
        return (c.date(bySettingHour: hour, minute: minute, second: 0, of: base) ?? base).timeIntervalSince1970
    }
    static var now: Double { at(0, 15, 16) }

    static func run(_ n: Int, _ selector: String, _ state: BuildState, _ start: Double, _ minutes: Double = 14, commit: String = "3fe21a90c1", repo: String = "backend", usual: Double? = nil) -> PipelineRun {
        PipelineRun(uuid: "r\(n)", ref: PipelineRef(workspace: "sample", repo: repo, number: n), state: state, selectorKey: selector, commit: commit, creator: "Sam", createdAt: start,
                    completedAt: state.isFinished ? start + minutes * 60 : nil, usualDuration: usual)
    }
    static func build(_ id: String, _ platform: String, _ version: String, _ number: String, _ state: BuildState, _ start: Double, commit: String) -> EASBuild {
        EASBuild(id: id, state: state, platform: platform, profile: "production", appVersion: version, buildVersion: number, commit: commit, createdAt: start, completedAt: state.isFinished ? start + 1500 : nil, url: URL(string: "https://expo.dev/b/\(id)")!)
    }
    static func sent(_ id: String, _ platform: String, _ version: String, _ status: String, _ at: Double, error: String? = nil) -> EASSubmissionInfo {
        EASSubmissionInfo(id: id, platform: platform, status: status, version: version, buildNumber: "48", profile: "production", createdAt: at, error: error)
    }
    static func update(_ id: String, _ branch: String, _ at: Double, runtime: String = "1.3.0", commit: String = "77aa10b2c3") -> EASUpdateGroup {
        EASUpdateGroup(group: id, branch: branch, message: "fix push sound", runtimeVersion: runtime, platforms: ["ios", "android"], createdAt: at, commit: commit, isRollback: false)
    }
    static func commit(_ sha: String, _ title: String, _ at: Double, branch: String? = nil, isMerge: Bool = true) -> ReleasesGit.Commit { .init(sha: sha, title: title, branch: branch, at: at, isMerge: isMerge) }

    static let config = LaunchConfig.sampleForReleases
    /// The gate comes from the app's own rules, as it does live.
    static func judge(_ i: inout ReleasesInput) {
        guard let c = config else { return }
        let builds = i.builds.map { BuildLite(platform: $0.platform, profile: $0.profile ?? "", version: $0.appVersion, commit: $0.commit, finished: $0.state == .succeeded, createdAt: $0.createdAt) }
        let subs = i.submissions.map { SubmissionLite(platform: $0.platform, status: $0.status, version: $0.version) }
        i.target = LaunchRules.target(builds: builds, c)
        i.gate = builds.isEmpty ? [] : LaunchRules.gate(builds: builds, submissions: subs, submissionsRead: i.submissionsRead, c, commitInBuild: { _ in true })
    }

    /// `kind`: next, sending, arriving, sent, failed, waiting, long, none, reading, broken, old, off.
    static func make(_ kind: String = "next") -> ReleasesInput {
        var i = ReleasesInput(now: now, runsSource: .fresh, submissionsRead: true, channels: ["production": "production", "development": "development", "preview": "preview"], appSource: .fresh, health: .ok)
        i.repos = [ReleasesRepo(name: "backend", path: "/sample/backend", isApp: false), ReleasesRepo(name: "mobile-app", path: "/sample/mobile-app", isApp: true)]
        switch kind {
        case "reading": i = ReleasesInput(now: now); return i
        case "off": i.runsSource = .off(reason: "Bitbucket is not set up."); i.appSource = .off(reason: "Expo is not set up."); i.repos = []; i.submissionsRead = false; i.health = nil; return i
        case "broken": i.runsSource = .failed(reason: "Bitbucket did not answer.", lastGood: nil); i.appSource = .failed(reason: "Expo did not answer.", lastGood: nil); i.submissionsRead = false; i.health = nil; return i
        case "none": i.health = nil; return i
        default: break
        }
        i.runs = [
            run(905, "custom:deploy-stage", .running, now - 7 * 60, commit: "3fe21a90c1", usual: 600),
            run(904, "custom:deploy-prod", .succeeded, at(0, 14, 50), commit: "91c0de4b22"),
            run(903, "custom:deploy-stage", .succeeded, at(0, 12, 23), commit: "91c0de4b22"),
            run(902, "custom:deploy-dev", .succeeded, at(0, 10, 36), commit: "3fe21a90c1"),
            run(901, "custom:deploy-search-dev", .succeeded, at(0, 8, 48), commit: "a01b22c33d"),
            run(880, "default:", .failed, at(0, 11, 0), commit: "c1"),
        ]
        i.builds = [build("b1", "ios", "1.3.0", "52", .succeeded, at(0, 9, 10), commit: "77aa10b2c3"), build("b2", "android", "1.3.0", "52", .failed, now - 40 * 60, commit: "77aa10b2c3"),
                    build("b3", "ios", "1.2.0", "48", .succeeded, at(-6, 9, 0), commit: "0aa0"), build("b4", "android", "1.2.0", "48", .succeeded, at(-6, 9, 0), commit: "0aa0")]
        i.submissions = [sent("s1", "ios", "1.2.0", "FINISHED", at(-5, 11, 0)), sent("s2", "android", "1.2.0", "FINISHED", at(-5, 11, 5))]
        i.updates = [update("u1", "development", at(0, 9, 2)), update("u2", "preview", at(-7, 10, 0), runtime: "1.2.0")]
        i.changes = ["backend": .known([commit("c1aaaaaaaa", "feat(parcels): parcel reminders (APP-41)", at(0, 10, 50)), commit("c2", "feat: push message rules", at(0, 9, 30)), commit("c3", "fix(login): faster login check", at(0, 9, 0)),
                                        commit("c4", "fix: missing parcel photos (APP-37)", at(-2, 12, 0)), commit("c5", "fix: late meter readings", at(-5, 12, 0)), commit("c6", "chore: safer file uploads", at(-5, 10, 0))]),
                     "mobile-app": .known([commit("m1", "feat(passes): gate names on passes", at(0, 12, 20)), commit("m2", "Add the booking calendar", at(-1, 11, 0)), commit("m3", "feat: flat photos", at(-2, 11, 0)),
                                       commit("m4", "Merged in fix/wrong-date-on-passes (pull request #12)", at(-1, 10, 0), branch: "fix/wrong-date-on-passes"), commit("m5", "perf: smaller app download", at(-2, 9, 0)), commit("m6", "Bump the map tool", at(-2, 8, 0), isMerge: false)])]
        i.runs[5].commit = "c1aaaaaaaa"
        switch kind {
        case "sent", "old", "sending", "arriving":
            i.runs.removeFirst()
            i.builds[1].state = .succeeded; i.builds[1].commit = "77aa10b2c3"
            i.submissions += [sent("s3", "ios", "1.3.0", "FINISHED", at(0, 13, 0)), sent("s4", "android", "1.3.0", kind == "sending" || kind == "arriving" ? "IN_PROGRESS" : "FINISHED", at(0, 13, 4))]
            // The last thing left: the backend is out already.
            if kind == "arriving" { i.changes["backend"] = .known([]) }
            if kind == "old" { i.runsSource = .old(at: at(0, 14, 2)); i.appSource = .failed(reason: "Expo did not answer.", lastGood: nil); i.health = .warn }
        case "waiting":
            i.runs[0].state = .paused; i.runs[0].stage = "PAUSED"; i.runs[0].usualDuration = nil
            i.builds[1].state = .running; i.builds[1].completedAt = nil; i.builds[1].usualDuration = 3600; i.submissionsRead = false
        case "failed":
            i.runs[0].state = .failed; i.runs[0].completedAt = now - 8 * 60; i.runs[0].createdAt = now - 20 * 60
            i.submissions.append(sent("s3", "ios", "1.3.0", "ERRORED", now - 600, error: "The build number was used before.")); i.changes["backend"] = .unread("the released commit is not on this Mac yet")
        case "outage":
            i.runsSource = .failed(reason: "Bitbucket did not answer.", lastGood: at(0, 14, 2)); i.appSource = .failed(reason: "Expo did not answer.", lastGood: at(0, 13, 58))
            i.troubles = ReleasesTrouble.of(ServiceHealth(eas: "partial outage", easDetail: "EAS Build: partial outage. Builds start late", bitbucket: "degraded", bitbucketDetail: "Minor Service Outage"), eas: true, bitbucket: true)
        case "long":
            for r in i.runs.indices { i.runs[r].usualDuration = 300 }
            i.runs += (0..<9).map { run(700 + $0, "custom:deploy-notification-preferences-import-stage", $0 == 0 ? .canceled : .succeeded, at(0, 1 + $0 / 2, $0 * 5)) }
            i.builds[0].appVersion = "2026.12.23"; i.builds[1].appVersion = "2026.12.23"
            i.updates[0].runtimeVersion = "f3a9c0d1e2b3a4c5d6e7f8"; i.updates[1].runtimeVersion = "f3a9c0d1e2b3a4c5d6e7f8"
            i.changes["mobile-app"] = .known((0..<34).map { n in commit("l\(n)", ["feat(notification-preferences): let every customer pick which messages reach them by app, by email and by text", "Bookings redesign round two with the calendar", "fix: InternationalisationOfAllNotificationTemplatesEverywhere", "refactor: one way to read a flat"][n % 4], at(-n / 3, 9, n)) })
        default: break
        }
        judge(&i)
        return i
    }
}

extension LaunchConfig {
    /// The launch settings for samples: the shape of launch.json with nothing of it.
    static let sampleForReleases: LaunchConfig? = {
        let json = """
        {"launchDate":"2099-01-01","targetVersion":"1.0.0","buildCommit":"77aa10b2c3",
         "api":{"service":"sample","env":"sample","metric":"sample","windowMinutes":60,"minRequests":200,"minBaselineRequests":200,"error5xxAmberPct":0.5,"error5xxRedPct":2,"p95AmberMs":300,"p95RedMs":1000,"trafficAmberPct":50,"trafficRedPct":20},
         "newApp":{"lib":"sample","observeEnvironment":"sample","observeDays":7,"minEvents":20,"minUsers":25,"errorUserAmberPct":1,"errorUserRedPct":2,"coldP90AmberSec":1.5,"coldP90RedSec":3,"ttiP90AmberSec":3,"ttiP90RedSec":6,"funnel":["a","b"],"funnelAmberPct":60,"funnelRedPct":30},
         "monitors":{"pushMatch":"sample"},
         "polling":{"datadogSeconds":60,"posthogSeconds":120,"observeSeconds":300,"reviewSeconds":120,"refreshCooldownSeconds":15},
         "work":{"linearMatch":"sample","linearStaleDays":5}}
        """
        if case .success(let c) = decode(Data(json.utf8)) { return c }
        return nil
    }()
}

private struct ReleasesPicture: View {
    @StateObject var page: ReleasesPageModel
    let query: String
    var picked: ReleasesPick?, over: ReleasesPick?
    var body: some View {
        DashPicture(pane: .builds, query: query) {
            ReleasesContent(snapshot: page.snapshot, query: query, picked: picked, over: over) { Image(systemName: "ellipsis").font(.system(size: 13, weight: .semibold)).foregroundStyle(DK.ink2).frame(width: 26, height: 22) }
        }
    }
}

@MainActor
enum ReleasesPicturePage {
    /// `--dashboard-render releases --state next|sending|arriving|sent|old|waiting|failed|outage|long|none|reading|broken|off [--query <text>]`,
    /// `--pick` and `--over` with `step:builds`, `change:3` (the fourth of the list) or `stage:0` (Backend; 1 iPhone app, 2 Android app).
    static func register() {
        DashRender.pages["releases"] = { a in
            let model = ReleasesPageModel(ReleasesSample.make(DashRender.option("--state", a) ?? "next"))
            return AnyView(ReleasesPicture(page: model, query: DashRender.option("--query", a) ?? "", picked: thing(DashRender.option("--pick", a), model.snapshot), over: thing(DashRender.option("--over", a), model.snapshot)))
        }
    }
    static func thing(_ text: String?, _ s: ReleasesSnapshot) -> ReleasesPick? {
        guard let parts = text?.split(separator: ":").map(String.init), parts.count == 2 else { return nil }
        if parts[0] == "step" { return .step(parts[1]) }
        guard let n = Int(parts[1]) else { return nil }
        if parts[0] == "change" { let all = s.changes(""); return all.indices.contains(n) ? .change(all[n].id) : nil }
        return ReleasesPlace(rawValue: parts[0]).flatMap { ReleasesReach.names.indices.contains(n) ? .part($0, ReleasesReach.names[n]) : nil }
    }
}

@MainActor
enum ReleasesPageCheck {
    nonisolated static func runIfAsked(_ arguments: [String]) {
        if arguments.contains("--releases-bench") { MainActor.assumeIsolated { ReleasesBench.run() } }
        guard arguments.contains("--releases-page-check") else { return }
        // Set before anything asks for a path: this check never reads or writes the app's own files.
        let own = NSTemporaryDirectory() + "releases-page-\(getpid())"
        setenv("CLAUDE_NOTCH_SESSIONS", own, 1); setenv("CLAUDE_NOTCH_SOCKET", own + ".sock", 1)
        let a = MainActor.assumeIsolated { rules() }, c = MainActor.assumeIsolated { layout() }
        let done = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var b = (checks: 0, failures: 0)
        Task.detached { b = await history(own); done.signal() }
        done.wait()
        try? FileManager.default.removeItem(atPath: own)
        let checks = a.checks + b.checks + c.checks, failures = a.failures + b.failures + c.failures
        print("releases-page-check: \(checks - failures)/\(checks) passed")
        exit(failures == 0 ? 0 : 1)
    }

    static func rules() -> (checks: Int, failures: Int) {
        var failures = 0, checks = 0
        func expect(_ ok: Bool, _ what: String) { checks += 1; if !ok { failures += 1; print("FAIL \(what)") } }
        func row(_ s: ReleasesSnapshot, _ p: ReleasesPlace, _ i: Int) -> ReleasesRow { s.panels.first { $0.place == p }!.rows[i] }

        // What a pipeline's name says.
        expect(ReleasesDeploy("custom:deploy-stage") == ReleasesDeploy("custom:\u{1F680} deploy stage") && ReleasesDeploy("custom:deploy-stage")?.place == .stage, "deploy-stage is Stage")
        expect(ReleasesDeploy("custom:deploy-search-prod")?.job == "search" && ReleasesDeploy("custom:deploy-search-prod")?.place == .production, "a job of its own keeps its name")
        expect(ReleasesDeploy("custom:deploy")?.place == nil && ReleasesDeploy("custom:deploy") != nil, "Deploy alone names no place")
        expect(ReleasesDeploy("default:") == nil && ReleasesDeploy("custom:seed-stage") == nil && ReleasesDeploy("branches:deploy-stage") == nil, "other pipelines are no deploys")

        // The next version.
        let next = ReleasesSample.make(), s = next.snapshot()
        expect(next.target == "1.3.0" && s.title.hasPrefix("1.3.0 needs ") && s.label == "Next release", "the newest production build is the target")
        expect(s.title == "1.3.0 needs \(s.openSteps) more steps" && s.openSteps == s.steps.filter(\.isOpen).count, "the sentence counts the open steps")
        expect(s.steps.first?.id == "builds" && s.steps.first?.tone == .failed && s.steps.first?.detail.hasPrefix("Android failed") == true, "a failed build is first and named")
        expect(s.detail == "Version 1.2.0 is out and healthy.", "what is out now")
        expect(s.panels.map(\.place) == [.dev, .stage, .production] && s.panels[2].version == "1.2.0", "three places, production has the version that is out")
        let dep = row(s, .stage, 0)
        expect(dep.tone == .working && dep.version == "commit 3fe21a9" && dep.fraction.map { abs($0 - 0.7) < 0.01 } == true, "a deploy shows its commit and how far it is")
        expect(s.panels[1].version == "1.2.0", "an app version that is there already is not arriving")
        expect(row(s, .production, 0).version == "commit 91c0de4", "a backend without a version says commit")
        expect(s.panels.flatMap(\.rows).allSatisfy { !($0.version ?? "").isEmpty || !$0.detail.isEmpty }, "no empty row")

        // A bar needs a usual time that is not over.
        var over = next; over.runs[0].usualDuration = 300
        expect(row(over.snapshot(), .stage, 0).fraction == nil && row(over.snapshot(), .stage, 0).detail == "Deploying, 7 min", "past its usual time: the time alone")
        over.runs[0].usualDuration = nil
        expect(row(over.snapshot(), .stage, 0).fraction == nil, "no usual time, no bar")
        over.runs[0].state = .canceled
        expect(row(over.snapshot(), .stage, 0).version == "commit 91c0de4" && row(over.snapshot(), .stage, 0).tone == .done, "a stopped deploy left the place as it was")
        over.runs[0].state = .failed; over.runs[0].completedAt = over.now - 60
        expect(row(over.snapshot(), .stage, 0).version == "commit 91c0de4" && row(over.snapshot(), .stage, 0).tone == .failed, "a failed deploy names what is still there")

        // Sent.
        let sent = ReleasesSample.make("sent"), t = sent.snapshot()
        expect(sent.isSent && t.label == "Latest release" && t.title == "1.3.0 is with both stores" && t.openSteps == 0, "a sent version has no steps left")
        expect(t.detail == "Sent today and healthy." && t.changesTitle == "Waiting for the next release", "sent and healthy")
        for kind in ["next", "sending", "arriving", "sent", "old", "waiting", "failed", "outage", "long", "none", "reading", "broken", "off"] {
            let all = String(describing: ReleasesSample.make(kind).snapshot()).lowercased()
            expect(!all.contains("not ready"), "\(kind): never says not ready")
        }
        let sending = ReleasesSample.make("arriving"), g = sending.snapshot()
        expect(!sending.isSent && g.label == "Next release" && g.title == "1.3.0 is on its way to Google Play" && g.steps.first { $0.isOpen }?.tone == .working && g.steps.allSatisfy { $0.tone != .failed }, "an upload on its way is no failure")
        expect(sending.liveVersion == "1.2.0" && g.detail == "Version 1.2.0 is out and healthy." && g.panels.last?.version == "1.2.0" && row(g, .production, 1).version == "1.3.0", "one store alone does not make a version out")
        var busy = sending; busy.runs = ReleasesSample.make().runs
        expect(busy.snapshot().title == "1.3.0 needs 2 more steps", "on its way, but a deploy is open too: the steps are counted")

        // The services' own status pages: named only while one of them says so, and only of what is set up.
        var ill = ServiceHealth(eas: "degraded", easDetail: "EAS Build: degraded performance"), both = ReleasesTrouble.of(ill, eas: true, bitbucket: true)
        expect(s.troubles.isEmpty && ReleasesTrouble.of(ServiceHealth(), eas: true, bitbucket: true).isEmpty, "all is well: no line")
        expect(both == [.init(id: "EAS degraded", detail: "EAS Build: degraded performance")] && ReleasesTrouble.of(ill, eas: false, bitbucket: true).isEmpty, "one service, with the page's own description, and only when it is set up")
        ill.bitbucket = "outage"; both = ReleasesTrouble.of(ill, eas: true, bitbucket: true)
        expect(both.map(\.id) == ["EAS degraded", "Bitbucket outage"] && both.allSatisfy { !$0.detail.isEmpty }, "both services, each with words to hover for")
        expect(ReleasesSample.make("outage").snapshot().troubles.count == 2, "the page gets them")

        // The production deploy: done only while nothing the page lists for the backend is waiting to go out.
        func deploy(_ i: ReleasesInput) -> ReleasesStep { i.snapshot().steps.first { $0.id == "deploy-production" }! }
        func backend(_ i: ReleasesInput) -> Int { i.snapshot().changes.filter { $0.source == "Backend" }.count }
        let left = deploy(next)
        expect(left.tone == .idle && left.isOpen && left.detail == "5 changes to go out" && left.more == ", 1 failed" && left.state == "Still to do" && left.button == nil && backend(next) == 6, "changes left: still to do, the merged ones counted and the failed one named")
        var calm = next; calm.runs.removeAll { $0.selectorKey == "default:" }
        expect(deploy(calm).detail == "6 changes to go out" && deploy(calm).more.isEmpty, "no failed pipeline: none is named")
        calm = next; calm.changes["backend"] = .known([ReleasesSample.commit("c1aaaaaaaa", "feat: one", next.now)])
        expect(deploy(calm).detail == "1 change, pipeline failed" && deploy(calm).isOpen, "only a failed change: not called merged")
        var clear = next; clear.changes["backend"] = .known([])
        expect(deploy(clear).tone == .done && !deploy(clear).isOpen && deploy(clear).state == "Done" && deploy(clear).detail.hasPrefix("Today, "), "no changes left: done, with its time")
        expect(clear.snapshot().openSteps == s.openSteps - 1 && clear.snapshot().title == "1.3.0 needs \(s.openSteps - 1) more steps", "the sentence counts the changes left as one step")
        var one = next; one.changes["backend"] = .known([ReleasesSample.commit("d1", "fix: one", one.now)])
        expect(deploy(one).detail == "1 change to go out", "one change")
        one.changes["backend"] = .known((0..<ReleasesGit.most).map { ReleasesSample.commit("d\($0)", "fix: one", one.now) })
        expect(deploy(one).detail == "\(ReleasesGit.most)+ changes to go out", "a list that was cut is no exact number")
        var unread = next; unread.changes["backend"] = nil
        func isGrey(_ s: ReleasesStep) -> Bool { s.tone == .idle && !s.isOpen && s.detail.hasPrefix("Last deploy today, ") && s.state == "Not known" }
        expect(isGrey(deploy(unread)) && unread.snapshot().isReadingChanges && unread.snapshot().openSteps == s.openSteps - 1, "changes not read yet: grey, not known, not counted")
        unread.changes["backend"] = .unread("its history could not be read")
        expect(isGrey(deploy(unread)) && unread.snapshot().changesNote != nil, "changes that could not be read: the same")
        var over2 = sent; over2.changes["backend"] = nil
        expect(isGrey(deploy(over2)), "release sent, changes not read: not done either")
        over2.changes["backend"] = .known([])
        expect(deploy(over2).tone == .done && deploy(over2).state == "Done", "release sent and none left: done")
        let later = deploy(sent)
        expect(later.detail == "5 changes to go out" && !later.isOpen && later.tone == .idle && later.state == "For the next release" && backend(sent) == 6, "release sent: the changes are said, not counted")
        var down = next; down.runs[1].state = .failed
        expect(deploy(down).tone == .failed && deploy(down).button == "Open the log", "a failed deploy stays failed")
        expect(s.steps.first { $0.id == "deploy-dev" }?.state == "Done" && s.steps.allSatisfy { $0.state != "Nothing to do" }, "a finished step says done")
        let told = ReleasesSample.make("sending").snapshot()
        expect(told.openSteps == 2 && told.title == "1.3.0 needs 2 more steps" && told.steps.prefix(2).map(\.id) == ["uploads", "deploy-production"], "an upload on its way and changes left: two steps, not only on its way")
        var gone = next; gone.runs.removeAll { $0.selectorKey == "custom:deploy-prod" }
        expect(!gone.snapshot().steps.contains { $0.id == "deploy-production" }, "no production deploy known: no step for it")
        gone.release = [ReleaseRow(repo: "backend", kind: .api, tag: "prod 91c0de4", ahead: 6, note: nil, deployedAt: ReleasesSample.at(-9, 10, 0))]
        expect(deploy(gone).detail == "5 changes to go out" && deploy(gone).isOpen && backend(gone) == 6, "a run too old for the list: Bitbucket's record of it counts the same")
        var moved = next; let old = moved.ranges, answers = moved.changes
        moved.take(answers, for: old)
        expect(moved.changes == answers, "answers to the same question are kept")
        moved.runs[1].commit = "3fe21a90c1"; moved.take(answers, for: old)
        expect(moved.changes["backend"] == nil && moved.changes["mobile-app"] != nil && isGrey(deploy(moved)), "after a new deploy the list from before it is not used")

        var free = sent; free.gate.removeLast()
        expect(sent.gate.count == 5 && free.isSent && free.snapshot().title == t.title, "no needed commit is set: no such step")
        var bad = sent; bad.health = .bad
        expect(bad.snapshot().detail == "Sent today. The app has problems.", "trouble is said, not healthy")
        bad.health = nil
        expect(bad.snapshot().detail == "Sent today.", "no health known: none claimed")

        // Missing and old data.
        let reading = ReleasesSample.make("reading").snapshot(), off = ReleasesSample.make("off").snapshot(), broken = ReleasesSample.make("broken").snapshot(), none = ReleasesSample.make("none").snapshot()
        expect(reading.title == "Reading the release" && reading.panels.allSatisfy { $0.version == "Reading" } && reading.isReadingChanges, "reading says so")
        expect(off.changesTitle == "What is in the next release" && off.changesNote == "Mobile app: not set up. Backend: not set up", "off: the changes say so too")
        expect(off.title == "The app is not set up" && off.panels[0].rows.allSatisfy { $0.detail == "Not set up" }, "off says so")
        expect(broken.title == "The release is not read" && broken.panels[0].rows.allSatisfy { $0.detail == "Not loaded" && $0.version == nil }, "failed says so")
        expect(none.title == "No production build read" && none.panels[0].rows[0].detail == "No deploy read", "nothing read yet says so")
        let waiting = ReleasesSample.make("waiting").snapshot()
        expect(waiting.steps.first { $0.id == "uploads" }?.detail == "Not read" && waiting.steps.first { $0.id == "uploads" }?.isOpen == false, "unread uploads are not a step to do")
        expect(row(waiting, .stage, 0).tone == .waiting && waiting.steps.first?.tone == .waiting, "a deploy that waits for a click is first")
        let failed = ReleasesSample.make("failed").snapshot()
        expect(row(failed, .production, 1).detail == "1.3.0 not sent" && row(failed, .production, 1).help == "The build number was used before.", "a refused upload says why")
        expect(row(failed, .production, 1).tone == .idle && row(failed, .production, 1).version == "1.2.0", "the version people have is no failure")
        func upload(_ i: ReleasesInput) -> ReleasesStep { i.snapshot().steps.first { $0.id == "uploads" }! }
        var play = ReleasesSample.make("failed"); play.submissions[2].platform = "android"; ReleasesSample.judge(&play)
        expect(upload(ReleasesSample.make("failed")).note == "Look in App Store Connect" && upload(ReleasesSample.make("failed")).tone == .failed && upload(play).note == "Look in Play Console", "a failed upload says where to look")
        // A failure is said at the top, in its row and over the opened step; the counts are as they were.
        expect(s.failure == "Android build failed 15 min ago" && failed.failure == "Android build failed 15 min ago, 2 more failed", "the headline names what failed, and how many more: \(s.failure ?? "-"), \(failed.failure ?? "-")")
        expect(upload(play).failure == "Google Play upload failed" && failed.steps.first { $0.id == "deploy-stage" }?.failure == "Deploy to stage failed 8 min ago", "a failed upload and a failed deploy have their own sentence")
        for kind in ["next", "sending", "arriving", "sent", "old", "waiting", "failed", "outage", "long", "none", "reading", "broken", "off"] {
            let one = ReleasesSample.make(kind).snapshot(), bad = one.steps.filter { $0.tone == .failed }
            expect((one.failure != nil) == !bad.isEmpty && (one.failure?.lowercased().contains("failed") ?? true), "\(kind): the headline says a failure when there is one, and only then")
            expect(one.steps.allSatisfy { ($0.state == "Failed") == ($0.tone == .failed) && ($0.short == "Failed") == ($0.tone == .failed) }, "\(kind): a failed step says Failed, never still to do")
            expect(bad.allSatisfy { $0.button != nil || !$0.note.isEmpty }, "\(kind): a failed step says where to go on")
        }
        // One failed deploy, three places on the page: all by the time it failed, not the time it started.
        let end = ReleasesSample.now - 8 * 60
        expect(failed.steps.first { $0.id == "deploy-stage" }?.detail == "Failed 8 min ago" && row(failed, .stage, 0).detail == "Failed 8 min ago" && failed.today.first { $0.tone == .failed }?.time == "Failed, " + ReleasesTime.clock(end), "a failed deploy has one time")
        expect(failed.changesNote == "Backend: the released commit is not on this Mac yet" && !failed.changes.isEmpty, "a part that is not read is named")

        // What is in it: only from what a title says.
        func kind(_ title: String, branch: String? = nil) -> ReleasesChange { ReleasesWords.change(.init(sha: "s", title: title, branch: branch, at: 0, isMerge: true), source: "App") }
        expect(kind("feat(x): add a map (APP-1)").kind == .new && kind("feat(x): add a map (APP-1)").title == "Add a map" && kind("feat(x): add a map (APP-1)").full.hasSuffix("(APP-1)"), "feat is new, the ticket stays on hover")
        expect(kind("fix: a crash").kind == .fixed && kind("chore: tidy").kind == .behind && kind("Bump a tool").kind == .behind, "fix and chore")
        expect(kind("Bookings round two").kind == .other && kind("Prefix the names").kind == .other && kind("Address book").kind == .other, "a title that does not say is Other")
        expect(kind("Merged in fix/late-meter (pull request #2)", branch: "fix/late-meter").title == "Late meter" && kind("Merged in fix/late-meter (pull request #2)", branch: "fix/late-meter").kind == .fixed, "a merge without a title: its branch")
        expect(s.changes.filter(\.hasFailed).map(\.title) == ["Parcel reminders"], "only the failed commit's own change is marked")
        expect(ReleasesWords.version("1.2.0") == "1.2.0" && ReleasesWords.version("f3a9c0d1e2") == nil && ReleasesWords.commit("abc") == nil, "a fingerprint is no version")

        // Today.
        expect(s.today.first?.time == "Now" && s.today.count == 6, "today: the running deploy first, then the finished ones and the update")
        expect(!s.today.contains { $0.what.contains("default") }, "a check run is not a deploy")

        // Where the page's words about age come from.
        expect(ReleasesPageModel.source(nil, now: 10) == .off(reason: "Bitbucket is not set up."), "no Bitbucket: off")
        expect(ReleasesPageModel.source(.ok, at: 100, good: nil, now: 5000) == .old(at: 100) && ReleasesPageModel.source(.ok, at: 100, good: nil, now: 200) == .fresh, "half an hour is old")
        expect(ReleasesPageModel.source(.failed("x"), at: 100, good: nil, now: 200) == .failed(reason: "x", lastGood: nil), "a failed read claims no time it did not see")
        return (checks, failures)
    }

    /// A real repository made for the check: the reader changes nothing in it and says what it cannot read.
    nonisolated static func history(_ own: String) async -> (checks: Int, failures: Int) {
        var failures = 0, checks = 0
        func expect(_ ok: Bool, _ what: String) { checks += 1; if !ok { failures += 1; print("FAIL \(what)") } }
        let path = own + "/repo"
        try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        let env = ["HOME": own, "PATH": "/usr/bin:/bin", "GIT_CONFIG_NOSYSTEM": "1", "GIT_AUTHOR_NAME": "t", "GIT_AUTHOR_EMAIL": "t@example.invalid", "GIT_COMMITTER_NAME": "t", "GIT_COMMITTER_EMAIL": "t@example.invalid"]
        @discardableResult func git(_ a: String...) -> String { runProcess("/usr/bin/git", ["-C", path] + a, environment: env, timeout: 15).map { String(decoding: $0.output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) } ?? "" }
        git("init", "-q", "-b", "main"); git("commit", "-q", "--allow-empty", "-m", "first")
        let from = git("rev-parse", "HEAD")
        git("checkout", "-q", "-b", "feat/map"); git("commit", "-q", "--allow-empty", "-m", "wip")
        git("checkout", "-q", "main"); git("merge", "-q", "--no-ff", "feat/map", "-m", "Merged in feat/map (pull request #1)", "-m", "feat: a map", "-m", "Approved-by: t")
        git("commit", "-q", "--allow-empty", "-m", "fix: a crash")
        let to = git("rev-parse", "HEAD"), reader = ReleasesGit()
        func read(_ from: String, _ to: String?, main: String? = "main", path p: String? = nil) async -> ReleasesGit.Answer? {
            await reader.read([ReleasesRange(repo: ReleasesRepo(name: "r", path: p ?? path, isApp: true, main: main), source: "App", from: from, to: to)])["r"]
        }
        guard case .known(let c)? = await read(from, nil) else { print("FAIL the history is read"); return (1, 1) }
        expect(c.map(\.title) == ["fix: a crash", "feat: a map"] && c.map(\.isMerge) == [false, true], "newest first, a pull request by its title, not its commits")
        if case .known(let none)? = await read(to, to) { expect(none.isEmpty, "nothing new is an empty list") } else { expect(false, "nothing new is an empty list") }
        func isUnread(_ a: ReleasesGit.Answer?) -> Bool { if case .unread? = a { true } else { false } }
        let gone = await read("1234567", nil), option = await read("--all", nil), away = await read(from, nil, path: own + "/none"), lost = await read(from, "7654321")
        expect(isUnread(gone) && isUnread(option) && isUnread(away) && isUnread(lost), "what is not here is unread, never empty")
        expect(git("status", "--porcelain").isEmpty && git("rev-parse", "HEAD") == to, "the repository is as it was")
        return (checks, failures)
    }
}
