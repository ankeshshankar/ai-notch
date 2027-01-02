import DashCore
import Foundation
import NotchCore

/// Made-up background work for the page's pictures, checks and bench. It goes through the page's own `TasksBook`.
/// "normal" is an afternoon with six chats; "many" has forty chats with ten tasks each; in "unread" and "blind" the log of a chat cannot be read.
@MainActor
enum TasksPageFixture {
    static let names = ["normal", "one", "ended", "many", "empty", "first", "off", "long", "unread", "blind"]
    static var clock: Double { ProductionFixture.clock }

    static func state(_ name: String, filter: TasksFilter = .all, sort: TasksSort = .active, query: String = "") -> TasksPageState { TasksBook(input(name)).state(filter: filter, sort: sort, query: query) }

    /// The colours of the picture's chats.
    static func seat() { for (k, kin) in [1, 0, 8, 4, 2, 3, 7, 5].enumerated() { _ = StudioCast.seat("t\(k)", not: Set(StudioKin.all.indices).subtracting([kin])) } }

    private static let mb: UInt64 = 1_048_576
    private static func task(_ chat: String, _ id: String, _ kind: BackgroundKind, _ plain: String?, _ command: String?, _ ago: Double, end: BackgroundEnd? = nil, endedAgo: Double = 0, ports: [Int] = [], pid: Int32? = 9) -> CommandsStore.TaskRow {
        CommandsStore.TaskRow(id: chat + "|" + id, taskId: id, sessionId: chat, owner: chat, kind: kind, plain: plain, command: command, start: clock - ago, end: end, endedAt: end == nil ? nil : clock - endedAgo,
                              pid: kind == .agent || end != nil ? nil : pid, pidStart: 1, ports: ports)
    }
    private static func command(_ id: String, _ text: String, plain: String?, owner: String, chat: String? = nil, mine: Bool = false, ago: Double, cpu: Double, memory: UInt64, folder: String, ports: [Int] = []) -> CommandsStore.Command {
        CommandsStore.Command(id: id, pid: 9, start: clock - ago, text: text, owner: owner, sessionId: chat, fromAgent: !mine, cwd: folder, cpu: cpu, memory: memory * mb, ports: ports, plain: plain)
    }

    static func input(_ name: String) -> TasksBook.Input {
        var i = TasksBook.Input()
        i.now = clock
        if name == "off" { i.isOff = true; return i }
        if name == "first" { i.hasScanned = false; return i }
        if name == "empty" { return i }
        // One chat whose log cannot be read, and nothing else to show.
        if name == "blind" { i.unread = 1; return i }
        if name == "many" { return many() }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        func chat(_ id: String, _ name: String, _ tool: String, _ folder: String) { i.chats[id] = .init(name: name, tool: tool, folder: folder) }
        func use(_ id: String, _ cpu: Double?, _ memory: UInt64) { i.use[id] = .init(cpu: cpu, memory: memory * mb); i.busy[id] = cpu ?? 0 }
        chat("t0", "Booking payment fix", "Claude Code", "backend"); chat("t1", "Visitor list redesign", "Claude Code", "mobile-app"); chat("t2", "Faster home screen", "Claude Code", "mobile-app")
        chat("t3", "Parcel search", "Codex", "backend"); chat("t4", "Website images", "Cursor Agent", "website"); chat("t5", "Dark mode icons", "Claude Code", "design-kit")
        i.tasks = [
            task("t0", "a", .shell, "Start the backend on port 3000", "npm run start:dev", 7900, ports: [3000, 9229]),
            task("t0", "b", .shell, "Run the payment tests", "npx jest payments --watch", 1260),
            task("t0", "c", .monitor, "Watch the stage log for errors", "tail -f logs/stage.log | grep -i error", 1240),
            task("t0", "d", .agent, "Check the refund rules", nil, 260),
            task("t0", "e", .shell, "Copy the sample bookings", "node scripts/seed.js --bookings 40", 400, end: .completed, endedAgo: 70),
        ]
        if name == "one" { i.tasks = Array(i.tasks.prefix(1)); use("t0|a", 0.02, 412); return i }
        if name == "ended" {
            i.tasks = [task("t0", "e", .shell, "Copy the sample bookings", "node scripts/seed.js --bookings 40", 400, end: .completed, endedAgo: 70),
                       task("t5", "a", .shell, "Export the icons", "node export.js --all", 300, end: .failed, endedAgo: 40)]
            return i
        }
        i.tasks += [
            task("t1", "a", .shell, "Start the app's dev server", "npx expo start --port 8081", 5400, ports: [8081]),
            task("t1", "b", .shell, "Build the app for the simulator", "xcodebuild -scheme App -configuration Debug build", 340),
            task("t1", "c", .agent, "Write the search tests", nil, 700), task("t1", "d", .agent, "Compare with the old screen", nil, 650),
            task("t1", "e", .shell, "Check the types", "npx tsc --noEmit", 190, end: .failed, endedAgo: 95),
            task("t1", "f", .shell, "Check the style rules", "npx eslint src --max-warnings 0", 180, end: .completed, endedAgo: 130),
            task("t2", "a", .monitor, "Measure the app start every minute", "while true; do ./measure.sh; sleep 60; done", 2300),
            task("t2", "b", .shell, nil, "python3 -m http.server 8000", 2250, ports: [8000]),
            task("t3", "a", .shell, "Build the search index", "node build-index.js --all", 95), task("t3", "b", .agent, "Read the old index", nil, 80),
            task("t5", "a", .shell, "Export the icons", "node export.js --all", 300, end: .failed, endedAgo: 40),
            task("t5", "b", .shell, "Make the icons smaller", "npx svgo icons", 280, end: .completed, endedAgo: 100),
            task("t5", "c", .shell, "Check the sizes", "du -sh icons", 270, end: .stopped, endedAgo: 120),
        ]
        i.commands = [
            command("c1", "npx sharp-cli resize 1600 images/*.png", plain: "Resize the website's images", owner: "Website images", chat: "t4", ago: 130, cpu: 1.74, memory: 690, folder: home + "/Code/website"),
            command("c2", "npm run storybook", plain: "Run Storybook", owner: "Terminal", mine: true, ago: 12_600, cpu: 0.03, memory: 540, folder: home + "/Code/design-kit", ports: [6006]),
            command("c3", "docker compose up", plain: nil, owner: "iTerm", mine: true, ago: 26_000, cpu: 0, memory: 88, folder: home + "/Code/backend"),
        ]
        i.busy["c1"] = 1.74
        use("t0|a", 0.06, 412); use("t0|b", 0.38, 820); use("t0|c", 0.004, 6); use("t1|a", 0.21, 1180); use("t1|b", 3.42, 2350); use("t2|a", 0.01, 14); use("t2|b", 0, 22); use("t3|a", 0.97, 310)
        // Two more chats could not be read; one of them said that three run. And which process runs the app's dev server is not certain.
        if name == "unread" {
            i.unread = 2; i.said = 3; i.use["t1|a"] = nil; i.busy["t1|a"] = nil
            if let k = i.tasks.firstIndex(where: { $0.id == "t1|a" }) { i.tasks[k].pid = nil; i.tasks[k].ports = [] }
        }
        if name == "long" {
            i.chats["t1"]?.name = "Visitor list redesign with the new filters and everything that came out of the last review"
            i.tasks[0].plain = "Start the backend with the sample bookings of the last two months, the payment provider's test account and the mail catcher"
            i.tasks[1].command = "npx jest payments refunds invoices reminders --watch --runInBand --coverage --reporters=default --testTimeout=60000 --maxWorkers=4 --silent=false"
        }
        return i
    }

    /// Forty chats with ten tasks each, and commands beside them. `turn` is the number of the scan: what a later one finds is a
    /// little different, as it is on a Mac where much runs.
    static func many(chats: Int = 40, each: Int = 10, turn: Int = 0) -> TasksBook.Input {
        var i = TasksBook.Input()
        i.now = clock + Double(turn) * 3
        let works = ["Run the tests", "Start the dev server", "Watch the log", "Build the app", "Check the types", "Read the old code", "Make the sample data", "Measure the start", "Compare the screens", "Write the notes"]
        let places = ["backend", "mobile-app", "website", "design-kit", "tools"], topics = ["Booking", "Visitor", "Parcel", "Payment", "Meter", "Notice", "Parking", "Room"], ends = ["rules", "search", "screen", "export", "tests"]
        for c in 0..<chats {
            let id = "m\(c)"
            i.chats[id] = .init(name: "\(topics[c % topics.count]) \(ends[c / topics.count % ends.count])", tool: c % 7 == 3 ? "Codex" : c % 9 == 5 ? "Cursor Agent" : "Claude Code", folder: places[c % places.count])
            let isOver = c % 10 == 9
            for k in 0..<each {
                let n = c * each + k, ended = isOver || k % 5 == 4, kind: BackgroundKind = k % 5 == 2 ? .monitor : k % 5 == 3 ? .agent : .shell
                i.tasks.append(.init(id: "\(id)|\(k)", taskId: "\(k)", sessionId: id, owner: id, kind: kind, plain: works[(c + k) % works.count] + (k >= works.count ? " again" : ""), command: kind == .agent ? nil : "npm run step-\(n) -- --part \(k)",
                                     start: clock - Double(9000 - n * 13 % 8000), end: ended ? (k % 10 == 4 && c % 4 == 0 ? .failed : .completed) : nil, endedAt: ended ? clock - Double(20 + n % 140) : nil,
                                     pid: ended || kind == .agent ? nil : Int32(1000 + n), pidStart: 1, ports: k == 1 && c % 4 == 0 && !ended ? [3000 + c] : []))
                if !ended, kind != .agent {
                    // A few are busy and change with every scan; the others stand still.
                    let isBusy = n % 13 == 0, share = isBusy ? 0.4 + Double((turn * 7 + n) % 9) / 100 : 0
                    i.use["\(id)|\(k)"] = .init(cpu: share, memory: UInt64(40 + n % 300) * mb); i.busy["\(id)|\(k)"] = isBusy ? 0.44 : 0
                }
            }
        }
        for k in 0..<4 { i.commands.append(command("mine\(k)", "npm run serve-\(k)", plain: "Serve part \(k)", owner: "Terminal", mine: true, ago: Double(900 + k * 400), cpu: 0, memory: 90, folder: "/work/part-\(k)", ports: [7000 + k])) }
        return i
    }
}
