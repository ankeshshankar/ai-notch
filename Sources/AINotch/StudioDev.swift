import AppKit
import DashCore
import NotchCore
import QuartzCore

// Dev only: the studio with made-up agents, drawn to files (`--studio-render <folder>`), without a window on the screen.

enum StudioFixture {
    static let agents: [StudioScene.Agent] = [
        agent("visitor", "Visitor list redesign", .tests, "Running visitor tests", 24), agent("booking", "Booking payment fix", .writes, "Fixing the charge", 18),
        agent("home", "Faster home screen", .looks, "Looking at the start screen", 11), agent("parcel", "Parcel search", .writes, "Writing the index", 26),
        agent("guest", "Guest pass sharing", .builds, "Building the app", 38), agent("flow", "New booking flow", .helpers, "Waiting on 3 helpers", 63),
        agent("remind", "Parcel reminders", .reads, "Reading the message list", 7), agent("slots", "Booking slot limits", .writes, "Changing the limits", 5),
    ]
    private static func agent(_ id: String, _ name: String, _ tool: StudioScene.Tool, _ step: String, _ minutes: Int) -> StudioScene.Agent { .init(id: id, name: name, status: .working, tool: tool, step: step, minutes: minutes) }

    static func scene(_ count: Int = 8, items: [StudioItem] = []) -> StudioScene {
        var s = StudioScene()
        s.agents = Array(agents.prefix(count))
        s.items = items
        s.week = 0.14
        s.background = 2
        for item in items.reversed() { if let i = s.agents.firstIndex(where: { $0.id == item.agent }) { s.agents[i].status = item.isRed ? .failed : .waiting } }
        return s
    }
    static func scene(_ count: Int = 8, _ names: String...) -> StudioScene { scene(count, items: names.compactMap { item($0) }) }

    /// What the pointer would be told about that room.
    static func hints(_ s: StudioScene, notices: [StudioNotice] = []) -> StudioHints {
        let calendar = Calendar.current, morning = calendar.nextDate(after: Date(), matching: DateComponents(hour: 9, minute: 0, weekday: 6), matchingPolicy: .nextTime)?.timeIntervalSince1970
        let limits = ToolLimits(fiveHour: .init(usedPercent: s.fiveHours.map { (1 - $0) * 100 } ?? 41, resetsAt: now + 6000, minutes: 300), weekly: .init(usedPercent: (1 - s.week) * 100, resetsAt: morning, minutes: 10080), plan: nil, at: now, source: "made up")
        return StudioHints(window: StudioAbout.window(s.production == .alert ? .alert(2) : s.production == .snoozed ? .snoozed(1) : .healthy, since: ago(9), until: s.production == .snoozed ? now + 3000 : nil,
                                                      release: s.release.map { .init(text: $0.isBad ? "The new version looks worse" : "Release on its way, 6 min", tone: $0.isBad ? .red : .plain) }, now: now),
                           rail: StudioAbout.rail(limits, now: now), reel: StudioAbout.reel(s.background, names: ["Stage server", "Test watcher"]),
                           host: StudioAbout.host(needs: s.items.count, working: s.agents.filter { $0.status == .working }.count, hasAlert: s.frontItem?.id == "production", quiet: "No agent is running."),
                           notices: notices, menu: StudioAbout.menu(hasVPN: true))
    }

    // MARK: what waits, by a short name

    static let now = Date().timeIntervalSince1970
    private static func ago(_ minutes: Double) -> Double { now - minutes * 60 }
    private static func ask(_ session: String, _ chat: String, _ tool: String = "Bash", _ detail: String = "", minutes: Double = 4, rules: [String] = [], more: Int = 0, questions: [ApprovalRequest.Question]? = nil, preview: [ApprovalRequest.PreviewLine]? = nil) -> NotchNeed? {
        // The words are part of the id: one chat can have more than one thing here.
        guard var request = try? JSONDecoder().decode(ApprovalRequest.self, from: Data(#"{"id":"fx-\#(session)-\#(tool)\#(preview?.count ?? 0)","session":"\#(session)","tool":"\#(tool)","detail":"","sessionRules":[],"since":0}"#.utf8)) else { return nil }
        request.detail = detail
        request.sessionRules = rules
        request.questions = questions
        request.preview = preview
        return .ask(.init(pending: .init(request: request, shownAt: 0), chat: chat, kind: "Claude Code", since: ago(minutes), more: more))
    }
    private static func question(_ text: String, _ options: [(String, String)], isMany: Bool = false) -> ApprovalRequest.Question { .init(text: text, header: nil, options: options.map(\.0), descriptions: options.map(\.1), multiSelect: isMany) }
    private static func failure(_ name: String, _ hand: HandOver?, _ title: String = "Tests failed") -> NotchNeed {
        .failure(FailedWork(work: name, mark: name + "|1", at: ago(12), title: title, name: "Parcel reminders", line: title == "Tests failed" ? "The step \u{201C}Unit tests\u{201D} did not pass." : nil, url: URL(string: "https://example.com/log"), startedAt: ago(24), session: "remind", handOver: hand))
    }
    private static func lines(_ text: String) -> [ApprovalRequest.PreviewLine] {
        text.split(separator: "\n", omittingEmptySubsequences: false).map { line in
            let kind: ApprovalRequest.PreviewLine.Kind = line.hasPrefix("+") ? .added : line.hasPrefix("-") ? .removed : .context
            return .init(kind, String(line.dropFirst()))
        }
    }
    private static let longEdit = lines("""
     export function HomeScreen() {
    -  const cards = await loadAllCards()
    -  const photos = await loadAllPhotos(cards)
    +  const cards = await loadCards({ first: 6 })
    +  const photos = useFirstPhotos(cards, { size: 'small' })
    +  useEffect(() => {
    +    loadCards({ after: 6 }).then(addCards)
    +  }, [])
     
       if (!cards.length) {
    -    return <Spinner />
    +    return <CardList cards={placeholders} isStill />
       }
       return <CardList cards={cards} photos={photos} />
     }
    """)
    private static let longPlan = lines("""
     # Booking in three steps
     1. Move the date step before the guest step
     2. Show the price while you choose
        - The price of the slot, then the guests on top of it
        - No price where the room is free
     3. Keep the old flow behind a switch
     4. Hold the slot for ten minutes, and say so on the screen
     # Checks
     5. Test on stage with made-up bookings
     6. Try it on a small phone and with large text
     7. Measure how long the first step takes to open
     # After it is out
     8. Watch the booking errors for a day
     9. Take the switch out after two weeks
    """)
    static let needs: [(name: String, need: NotchNeed)] = [
        ("approval", ask("booking", "Booking payment fix", "Bash", "npm run stage:update", minutes: 18, rules: ["Bash(npm run stage:update)"], more: 2)),
        ("long", ask("parcel", "Parcel search", "Bash", "npx ts-node scripts/build-search-index.ts --source parcels --since 2026-12-01 --batch-size 500 --retry 3 --skip-empty --report ./reports/index-run.json && node scripts/check-index.js --compare ./reports/last-run.json --fail-on-missing && rm -rf ./tmp/index-cache", minutes: 1, rules: ["Bash(npx ts-node:*)"])),
        ("question", ask("visitor", "Visitor list redesign", "AskUserQuestion", minutes: 2, questions: [question("Where should past visitors go?", [("Keep them in the list", "Past visitors stay under the new ones, in grey"), ("Move them to a History tab", "A second tab holds every visit older than today"), ("Hide them after 7 days", "The list stays short; search still finds them")])])),
        ("several", ask("flow", "New booking flow", "AskUserQuestion", minutes: 1, questions: [question("Which day should open first?", [("Today", "Even when every slot is taken"), ("The next free day", "Skips days with nothing free")]),
                                                                                               question("What happens to a half-made booking?", [("Keep it for 10 minutes", "The slot stays held while you decide"), ("Let it go at once", "Others can take the slot straight away"), ("Ask when leaving", "A short question before it closes")])])),
        ("many", ask("guest", "Guest pass sharing", "AskUserQuestion", minutes: 3, questions: [question("Which ways to share should it offer?", [("Messages", "A picture of the pass and a short text"), ("Mail", "The pass as a file"), ("Copy a link", "The link works for one day")], isMany: true)])),
        // The longest a question can be: six options, words that wrap, a chat's name that does not fit.
        ("form", ask("home", "Visitor history for the whole building and its guests", "AskUserQuestion", minutes: 6, questions: [
            question("Which of these should the first release of the visitor history contain, given that the older app shows only the last thirty days?", [("Name and flat", "What the visitor typed at the gate, and the flat they came to."), ("The picture taken at the gate", "Only for visits after March; the older ones have none, and it takes about a day to copy the rest of them into the new table before it can show them."), ("Phone number", ""), ("Vehicle", "Its number and its kind."), ("Who let them in", ""), ("How long they stayed", "")], isMany: true),
            question("Which day first?", [("Today", ""), ("Yesterday", "")]), question("Which order?", [("Newest", ""), ("Oldest", "")])])),
        ("edit", ask("home", "Faster home screen", "Edit", "~/Code/made-up/src/home/HomeScreen.tsx", minutes: 1, rules: ["Edit(src/home/**)"], preview: [.init(.removed, "const cards = await loadAllCards()"), .init(.added, "const cards = await loadCards({ first: 6 })"), .init(.added, "loadCards({ after: 6 }).then(addCards)"), .init(.context, "return <CardList cards={cards} />")])),
        ("plan", ask("flow", "New booking flow", "ExitPlanMode", minutes: 1, rules: ["accept edits"], preview: ["1. Move the date step before the guest step", "2. Show the price while you choose", "3. Keep the old flow behind a switch", "4. Test on stage with made-up bookings"].map { .init(.context, $0) })),
        // Longer than the board: what follows shows at the lower edge, and scrolls.
        ("long-edit", ask("home", "Faster home screen", "Edit", "~/Code/made-up/src/home/HomeScreen.tsx", minutes: 1, rules: ["Edit(src/home/**)"], preview: longEdit)),
        ("long-plan", ask("flow", "New booking flow", "ExitPlanMode", minutes: 1, rules: ["accept edits"], preview: longPlan)),
        ("chat", .chat(.init(session: "slots", name: "Booking slot limits", reason: "Claude needs your answer to go on", since: ago(9)))),
        ("stopped", .stopped(StoppedAgent(session: "parcel", name: "Parcel search", reason: "The model did not answer in time", at: ago(3)))),
        ("failure", failure("failure", .ready)), ("handed", failure("handed", .sent)), ("copied", failure("copied", .copied)), ("deploy", failure("deploy", nil, "Deploy failed")),
        ("production", .production(ProductionAlert(names: ["Checkout replies are slow", "Login errors are high"], first: nil, since: ago(9)))),
        ("stuck", .stuck([AgentStop(kind: .stuck, session: "guest", name: "Guest pass sharing", chat: "Guest pass sharing", since: ago(25))])),
        ("stucks", .stuck(["Phone checker", "Price checker", "Parcel search"].map { AgentStop(kind: .stuck, session: "flow", agent: $0, name: $0, chat: "New booking flow", since: ago(14)) })),
        ("reminder", .reminder(DueReminder(reminder: Reminder(kind: .agent, key: "slots", name: "Booking slot limits"), line: "You asked to be reminded at 1:15 AM."))),
        ("merge", .reminder(DueReminder(reminder: Reminder(kind: .pullRequest, key: "made/up#214", name: "Guest pass sharing"), line: "You asked to be reminded at 1:15 AM."))),
    ].compactMap { name, need in need.map { (name, $0) } }

    static func need(_ id: String) -> NotchNeed? { needs.first { $0.need.id == id }?.need }
    static func item(_ name: String, page: Int = 0, picks: [Int: Set<String>] = [:], waited: Double? = nil) -> StudioItem? {
        guard let need = needs.first(where: { $0.name == name })?.need else { return nil }
        let asking = waited.flatMap { minutes in need.session.map { AgentStop(kind: .waits, session: $0, name: "Booking payment fix", chat: "Booking payment fix", since: ago(minutes)) } }
        return StudioMap.item(need, now: now, page: page, picks: picks, asking: asking)
    }

    /// `--studio-scene 8,approval`: that many agents and these items, in a preview.
    static let flag = "--studio-scene"
    static var asked: StudioScene? {
        let args = CommandLine.arguments
        guard args.contains("--preview"), let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
        let words = args[i + 1].split(separator: ",").map(String.init)
        return scene(words.first.flatMap(Int.init) ?? 8, items: words.compactMap { item($0) })
    }
    /// `--sky <HH:mm>`: the window as at that time today, in a preview of the chats in CLAUDE_NOTCH_SESSIONS.
    static let sky: StudioScene.Sky? = {
        let args = CommandLine.arguments
        guard args.contains("--preview"), let i = args.firstIndex(of: "--sky"), i + 1 < args.count else { return nil }
        let time = args[i + 1].split(separator: ":").compactMap { Int($0) }
        return time.count == 2 ? Calendar.current.date(bySettingHour: time[0], minute: time[1], second: 0, of: Date()).map { .at($0) } : nil
    }()
}

@MainActor
enum StudioRender {
    static let flag = "--studio-render"
    private struct Shot {
        var name: String, size: CGSize, isLight = false
        var camera = CGSize(width: 220, height: 38), hasCamera = true, isCalm = false
        var make: (StudioView) -> Void
    }

    static func run(_ args: [String]) {
        guard let i = args.firstIndex(of: flag), i + 1 < args.count else { FileHandle.standardError.write(Data("usage: \(flag) <folder>\n".utf8)); exit(2) }
        NSApp.setActivationPolicy(.accessory)
        let folder = URL(fileURLWithPath: args[i + 1], isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let only = args.firstIndex(of: "--only").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }
        StudioRenderer.prepare {
            guard StudioRenderer.shared != nil || StudioRenderer.isOff else { print("no Metal: \(StudioRenderer.failure ?? "")"); exit(1) }
            Task { @MainActor in
                for shot in shots where only.map({ shot.name.contains($0) }) ?? true { await draw(shot, to: folder.appendingPathComponent(shot.name + ".png")); print(shot.name) }
                exit(0)
            }
        }
    }

    private static var shots: [Shot] {
        typealias F = StudioFixture
        func open(_ scene: StudioScene, _ seconds: Double = 3) -> (StudioView) -> Void { { v in v.show(scene); v.setOpen(true); v.advance(seconds) } }
        func shut(_ scene: StudioScene, _ seconds: Double = 0.5) -> (StudioView) -> Void { { v in v.show(scene); v.advance(seconds) } }
        func comes(_ names: [String], after seconds: Double, _ count: Int = 8) -> (StudioView) -> Void { { v in v.show(F.scene(count)); v.advance(1); v.show(F.scene(count, items: names.compactMap { F.item($0) })); v.advance(seconds) } }
        var list = [
            Shot(name: "open-01-all-quiet", size: CGSize(width: 720, height: 240), make: open(F.scene(0))),
            Shot(name: "open-02-eight-work", size: CGSize(width: 720, height: 240), make: open(F.scene())),
            Shot(name: "open-03-approval", size: CGSize(width: 720, height: 460), make: open(F.scene(8, "approval"))),
            Shot(name: "open-14-three-need-you", size: CGSize(width: 720, height: 400), make: open(F.scene(8, "approval", "question", "failure"))),
            Shot(name: "open-13-long-command", size: CGSize(width: 720, height: 460), make: open(F.scene(8, "long"))),
        ]
        // One of each thing that can be on the board.
        let tall = CGSize(width: 720, height: 520)
        for (name, item) in [("question", F.item("question")), ("one-of-two", F.item("several")), ("two-of-two", F.item("several", page: 1, picks: [0: ["Today"], 1: ["Let it go at once"]])), ("pick-several", F.item("many", picks: [0: ["Messages", "Copy a link"]])),
                             ("longest-question", F.item("form", picks: [0: ["Name and flat"]])), ("file-change", F.item("edit")), ("plan", F.item("plan")), ("chat-waits", F.item("chat")), ("asks-by-itself", F.item("approval", waited: 6)), ("stopped", F.item("stopped")),
                             ("tests-failed", F.item("failure")), ("handed-over", F.item("handed")), ("copied", F.item("copied")), ("deploy-failed", F.item("deploy")), ("production-alert", F.item("production")), ("looks-stuck", F.item("stuck")), ("several-stuck", F.item("stucks")),
                             ("reminder", F.item("reminder")), ("reminder-pull-request", F.item("merge"))] {
            guard let item else { continue }
            list.append(Shot(name: "item-\(name)", size: item.name.hasPrefix("Visitor history") ? CGSize(width: 720, height: 660) : tall, make: { v in
                var scene = F.scene(items: [item])
                if item.id == "production" { scene.production = .alert }
                open(scene)(v)
            }))
        }
        // The pointer on something, the menu, notices, a release.
        func points(_ scene: StudioScene, _ x: Double, _ y: Double, notices: [StudioNotice] = []) -> (StudioView) -> Void {
            { v in open(scene)(v); v.hint(F.hints(scene, notices: notices)); v.advance(0.5); v.over.rest(at: SIMD2(x, y)); v.advance(1) }
        }
        let room = CGSize(width: 720, height: 460), quiet = CGSize(width: 720, height: 240)
        var boat = F.scene(8, "approval"), snoozed = F.scene(8), nearly = F.scene(), many = F.scene(8, "production")
        boat.release = .init(progress: 0.45)
        snoozed.production = .snoozed
        nearly.fiveHours = 0.08
        many.production = .alert
        many.extra = 2
        let notices = [StudioNotice(id: "vpn", text: "VPN is off"), StudioNotice(id: "memory", text: "Memory nearly full"), StudioNotice(id: "builds", text: "2 builds running", isCalm: true)]
        list += [
            Shot(name: "over-1-name", size: room, make: points(F.scene(8, "approval"), StudioSize.slotX(3), 120)), Shot(name: "over-2-window-release-notices", size: room, make: points(boat, 0, 70, notices: notices)),
            Shot(name: "over-3-rail", size: quiet, make: points(nearly, -150, 45)), Shot(name: "over-4-reel-snoozed", size: quiet, make: points(snoozed, -54, 150)), Shot(name: "over-5-window-snoozed", size: quiet, make: points(snoozed, 0, 70)),
            Shot(name: "over-6-ten-agents-alert", size: room, make: points(many, 0, 140, notices: notices)),
            Shot(name: "over-7-menu", size: quiet, make: { v in points(F.scene(), 0, 0)(v); v.setMenu(true); v.advance(1) }), Shot(name: "over-8-menu-with-board", size: room, make: { v in points(F.scene(8, "approval"), 0, 0, notices: notices)(v); v.setMenu(true); v.advance(1) }),
            Shot(name: "over-9-keys", size: room, make: { v in v.track(nil, names: true); open(F.scene(8, "approval"))(v); v.hint(F.hints(F.scene(8, "approval"))); v.over.rest(at: nil); v.advance(1) }),
        ]
        let bar = CGSize(width: 720, height: 90)
        for light in [false, true] {
            let end = light ? "-light" : "-dark"
            list += [
                Shot(name: "closed-01-quiet" + end, size: bar, isLight: light, make: shut(F.scene(0))), Shot(name: "closed-02-one-works" + end, size: bar, isLight: light, make: shut(F.scene(1))),
                Shot(name: "closed-04-eight-work" + end, size: bar, isLight: light, make: shut(F.scene())), Shot(name: "closed-05-needs-you" + end, size: bar, isLight: light, make: comes(["approval"], after: 2)),
                Shot(name: "closed-06-needs-you-later" + end, size: bar, isLight: light, make: comes(["approval"], after: 8)), Shot(name: "closed-07-several" + end, size: bar, isLight: light, make: comes(["approval", "question"], after: 8)),
                Shot(name: "closed-08-failure" + end, size: bar, isLight: light, make: comes(["failure"], after: 2)), Shot(name: "closed-09-production" + end, size: bar, isLight: light, make: comes(["production"], after: 2)),
                Shot(name: "closed-11-finished" + end, size: bar, isLight: light, make: { v in v.show(F.scene(1)); v.advance(1); var s = F.scene(1); s.agents[0].status = .finished; v.show(s); v.advance(0.8) }),
                Shot(name: "closed-12-notice" + end, size: bar, isLight: light, make: { v in v.show(F.scene(2)); v.advance(1); v.tell("VPN is off"); v.advance(1) }),
                Shot(name: "closed-13-limit" + end, size: bar, isLight: light, make: { v in v.show(F.scene(2)); v.advance(1); v.tell("6% of the week left", for: 6); v.advance(1) }),
            ]
        }
        // A screen without a camera, a low menu bar, the percent that stays, Reduce Motion.
        let flat = CGSize(width: 120, height: 24)
        func stays(_ text: String, _ isRed: Bool, _ count: Int) -> (StudioView) -> Void { { v in v.setStanding((text, isRed)); shut(F.scene(count))(v) } }
        for light in [false, true] {
            let end = light ? "-light" : "-dark"
            list += [
                Shot(name: "flat-1-quiet" + end, size: bar, isLight: light, camera: flat, hasCamera: false, make: shut(F.scene(0))), Shot(name: "flat-2-eight-work" + end, size: bar, isLight: light, camera: flat, hasCamera: false, make: shut(F.scene())),
                Shot(name: "flat-3-needs-you" + end, size: bar, isLight: light, camera: flat, hasCamera: false, make: comes(["approval"], after: 2)), Shot(name: "flat-4-failure" + end, size: bar, isLight: light, camera: flat, hasCamera: false, make: comes(["failure", "approval"], after: 8)),
                Shot(name: "low-1-needs-you" + end, size: bar, isLight: light, camera: CGSize(width: 185, height: 32), make: comes(["approval"], after: 2)),
                Shot(name: "limit-1-works" + end, size: bar, isLight: light, make: stays("72%", false, 3)), Shot(name: "limit-2-nearly-out" + end, size: bar, isLight: light, make: stays("94%", true, 0)),
            ]
        }
        list += [
            Shot(name: "flat-5-open", size: CGSize(width: 720, height: 460), camera: flat, hasCamera: false, make: open(F.scene(8, "approval"))),
            Shot(name: "calm-1-open", size: CGSize(width: 720, height: 460), isCalm: true, make: open(F.scene(8, "approval"))),
        ]
        // The way open and closed, in steps.
        for (i, at) in [0.03, 0.08, 0.14, 0.22, 0.34, 0.6].enumerated() {
            list.append(Shot(name: "way-open-\(i + 1)", size: CGSize(width: 720, height: 460), make: { v in v.show(F.scene()); v.advance(1); v.show(F.scene(8, "approval")); v.advance(8); v.setOpen(true); v.advance(at) }))
        }
        for (i, at) in [0.05, 0.12, 0.2, 0.3].enumerated() {
            list.append(Shot(name: "way-shut-\(i + 1)", size: CGSize(width: 720, height: 460), make: { v in v.show(F.scene(8, "approval")); v.setOpen(true); v.advance(3); v.setOpen(false); v.advance(at) }))
        }
        for (i, at) in [0.12, 0.3, 0.45, 0.7, 1.2].enumerated() {
            list.append(Shot(name: "way-allowed-\(i + 1)", size: CGSize(width: 720, height: 460), make: { v in
                v.show(F.scene(8, "approval")); v.setOpen(true); v.advance(3)
                v.onReady = { v.show(F.scene()) }
                v.react(F.item("approval")!.id, .glad)
                v.advance(at)
            }))
        }
        return list
    }

    private static func draw(_ shot: Shot, to url: URL) async {
        let box = CGRect(x: 0, y: 0, width: 796, height: 700)
        let view = StudioView(notch: shot.camera)
        view.setNotch(shot.camera, hasCamera: shot.hasCamera)
        if shot.isCalm { view.engine.calm = true }
        let window = NSWindow(contentRect: box, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = view
        view.setLight(shot.isLight)
        view.layoutSubtreeIfNeeded()
        shot.make(view)
        try? await Task.sleep(for: .milliseconds(120))
        save(view, shot.size, isLight: shot.isLight, to: url)
    }
    /// The studio as it is now, over the made-up desktop.
    static func save(_ view: StudioView, _ size: CGSize, isLight: Bool = false, to url: URL) {
        let camera = CGSize(width: view.engine.notch.width, height: view.engine.notch.height)
        let w = Int(size.width * 2), h = Int(size.height * 2)
        guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        context.translateBy(x: 0, y: CGFloat(h))
        context.scaleBy(x: 2, y: -2)
        wall(context, size, isLight: isLight)
        // The camera housing, which is black whatever is drawn.
        if view.engine.hasCamera {
            context.addPath(StudioShape.path(x: size.width / 2, width: camera.width, height: camera.height, radius: 9, flare: 6))
            context.setFillColor(.black)
            context.fillPath()
        }
        view.paint(in: context, width: size.width)
        guard let image = context.makeImage() else { return }
        try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: url)
    }

    /// The made-up desktop of the design's pictures.
    private static func wall(_ c: CGContext, _ size: CGSize, isLight: Bool) {
        func color(_ hex: Int, _ a: Double = 1) -> CGColor { CGColor(srgbRed: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255, alpha: a) }
        let stops = isLight ? [color(0xdfeaf6), color(0xe9edf3), color(0xf3ece4)] : [color(0x1b2b45), color(0x16203a), color(0x0c1122)]
        guard let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: stops as CFArray, locations: [0, 0.5, 1]) else { return }
        c.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: size.width / 2, y: 1100), options: .drawsAfterEndLocation)
        c.setFillColor(isLight ? color(0xffffff, 0.35) : color(0x000000, 0.25))
        c.fill(CGRect(x: 0, y: 0, width: size.width, height: 38))
    }
}
