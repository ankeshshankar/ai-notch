import AppKit
import DashCore
import NotchCore
import SwiftUI

/// Made-up reminders for pictures and checks, at 3:40 PM.
@MainActor
enum RemindersFixture {
    static func store(_ all: [Reminder] = [], pinned: String? = nil, now: Double = TodayFixture.clock) -> Reminders {
        let s = Reminders(defaults: nil, list: ReminderList(all))
        s.clock = { now }; s.pinned = pinned
        return s
    }

    /// `--remind`: what the pictures of the Pull requests and Agents pages show.
    static func pages() {
        let now = TodayFixture.clock
        Reminders.shared = store([Reminder(kind: .pullRequest, key: "acme/backend#103", name: "Booking slot limits", setAt: now, at: now + 7200),
                                  Reminder(kind: .pullRequest, key: "acme/backend#104", name: "Faster member search", setAt: now - 7200, at: now, cameAt: now),
                                  Reminder(kind: .agent, key: "a4", name: "", setAt: now, at: now + 1800),
                                  Reminder(kind: .agent, key: "a3", name: "", setAt: now - 7200, at: now, cameAt: now)], pinned: DashRender.option("--remind", CommandLine.arguments))
    }

    /// `--dashboard-render reminders <out.png>`: every state of the pill and both menus, as the owner's picture 09.
    static func register() {
        DashRender.pages["reminders"] = { _ in AnyView(States().padding(24)) }
    }

    private struct States: View {
        private let now = TodayFixture.clock
        private let thing = Reminder(kind: .pullRequest, key: "x/y#1", name: "Clean up old logs"), agent = Reminder(kind: .agent, key: "p", name: "Parcel search")
        private var nine: Double { Calendar.current.startOfDay(for: Date(timeIntervalSince1970: now)).timeIntervalSince1970 + 9 * 3600 }
        private func set(_ r: Reminder, at: Double, came: Double? = nil) -> Reminders { var r = r; r.setAt = at - 7200; r.at = at; r.cameAt = came; return store([r]) }

        var body: some View {
            VStack(alignment: .leading, spacing: 22) {
                HStack(alignment: .top, spacing: 20) {
                    cell("Pointer on the row", thing, store(), "Needs one approval")
                    cell("Set", thing, set(thing, at: now + 7200), "Needs one approval")
                    cell("Set for tomorrow", thing, set(thing, at: nine + 86_400), "Needs one approval")
                }
                HStack(alignment: .top, spacing: 20) {
                    cell("Click it", thing, store(), "Needs one approval", open: "In 2 h")
                    cell("Click the bell", thing, set(thing, at: now + 7200), "Needs one approval", open: "Remove reminder")
                    VStack(spacing: 22) {
                        cell("Time is up", thing, set(thing, at: now, came: now), "Needs one approval")
                        cell("The Mac was asleep", thing, set(thing, at: nine, came: nine + 3000), "Needs one approval")
                    }
                }
                HStack(alignment: .top, spacing: 20) {
                    cell("On an agent", agent, set(agent, at: now + 1800), "Writing the index, 12 min")
                    cell("Agent finished first", agent, set(agent, at: now, came: now), "Finished 8 min ago")
                    Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
                }
                Spacer(minLength: 0)
            }
        }

        private func cell(_ title: String, _ r: Reminder, _ store: Reminders, _ line: String, open: String? = nil) -> some View {
            VStack(alignment: .trailing, spacing: 8) {
                Text(title).font(.dk(.cardName)).foregroundStyle(DK.ink1).frame(maxWidth: .infinity, alignment: .leading)
                HStack {
                    VStack(alignment: .leading, spacing: 3) { Text(r.name).font(.dk(.row)).foregroundStyle(DK.ink1); Text(line).font(.dk(.body)).foregroundStyle(DK.ink2) }.lineLimit(1)
                    Spacer(minLength: 8)
                    if open != nil { RemindFace(reminder: store.list[r.id], now: now, open: true) } else { RemindPill(thing: r, store: store, menu: .constant(false)) }
                }.padding(.horizontal, 17).frame(height: 65).dkPanel(h: 0, v: 0)
                if let open { RemindMenu(thing: r, store: store, hovered: open) {}.background(DK.popover, in: .rect(cornerRadius: 12)).overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(DK.ink(0.14)) } }
            }.frame(maxWidth: .infinity)
        }
    }
}

/// `AINotch --reminders-check`: reminders over a restart, a sleep, a merge and a locked screen, and the pill's own click.
/// Made-up reminders in a settings file of its own; no network, no notification, nothing on the screen.
@MainActor
enum RemindersCheck {
    nonisolated static func runIfAsked(_ arguments: [String]) {
        guard arguments.contains("--reminders-check") else { return }
        exit(MainActor.assumeIsolated { check() })
    }

    private static func spin(_ seconds: Double, until done: () -> Bool = { false }) {
        let end = Date().addingTimeInterval(seconds)
        while !done(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    }

    private static func check() -> Int32 {
        var failures = 0, checks = 0
        func expect(_ ok: Bool, _ what: String) { checks += 1; if !ok { failures += 1; print("FAIL \(what)") } }
        let suite = "reminders-\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else { return 1 }
        defer { defaults.removePersistentDomain(forName: suite) }
        let zero = Date().timeIntervalSince1970
        let pr = Reminder(kind: .pullRequest, key: "acme/app#7", name: "Clean up old logs"), agent = Reminder(kind: .agent, key: "t-chat", name: "Parcel search")
        var told: [[String]] = [], posted: [DueReminder] = [], opened: [String] = [], asked: [String] = [], locked = false, now = zero
        var answer: (String) async -> Bool? = { _ in false }
        func fresh(_ defaults: UserDefaults?) -> Reminders {
            let r = Reminders(defaults: defaults)
            told = []; posted = []; opened = []; asked = []; locked = false
            r.clock = { now }; r.isLocked = { locked }; r.post = { posted += $0 }
            r.onTell = { told.append($0.map(\.id)) }; r.onOpen = { opened.append($0.id) }
            r.isClosed = { id in asked.append(id); return await answer(id) }
            r.describe = { _ in "It is still open." }
            return r
        }

        // Kept over a restart; told once.
        var r = fresh(defaults)
        r.set(pr, .halfHour); r.set(agent, .twoHours)
        r = fresh(defaults)
        expect(r.list.all.count == 2 && r.list[pr.id]?.at == zero + 1800 && r.list[agent.id]?.at == zero + 7200, "both are there after a restart, with their times")
        r.tick(zero + 1799); spin(0.1)
        expect(told.isEmpty && asked.isEmpty, "nothing before its time, and Bitbucket is not asked")
        r.tick(zero + 1800); spin(0.2); r.tick(zero + 1801)
        expect(told == [[pr.id]] && asked == [pr.key], "it comes at its time, after one question to Bitbucket: \(told) \(asked)")
        for i in 2..<60 { r.tick(zero + 1800 + Double(i)) }
        expect(told.count == 1 && asked.count == 1 && r.list.due.map(\.id) == [pr.id], "once, and it stays until something is done with it")
        r = fresh(defaults); r.tick(zero + 1900); spin(0.1)
        expect(told.isEmpty && r.list.due.map(\.id) == [pr.id], "a restart keeps it amber and does not tell it again")

        // The buttons.
        now = zero + 1900
        r.act(.later, r.list.due[0])
        expect(r.list.due.isEmpty && r.list[pr.id]?.at == zero + 3700, "In 30 min sets it again")
        r.tick(zero + 3700); spin(0.2); r.tick(zero + 3701)
        expect(told == [[pr.id]], "and it comes again")
        r.act(.open, r.list.due[0])
        expect(opened == [pr.id] && r.list[pr.id] == nil, "Open opens it and ends the reminder")

        // Asleep over the time of an agent's: shown on the first look after it.
        r.tick(zero + 40_000)
        expect(told.last == [agent.id] && r.list.due.first?.isLate == true && asked == [pr.key], "after a sleep it comes at once, and an agent needs no question")
        r.act(.done, r.list.due[0])
        expect(fresh(defaults).list.all.isEmpty, "Done ends it, also after a restart")

        // Merged first, or not known.
        now = zero
        func due(_ reply: @escaping (String) async -> Bool?) -> Reminders { answer = reply; let r = fresh(nil); r.set(pr, .halfHour); return r }
        r = due { _ in true }; r.tick(zero + 1800); spin(0.2); r.tick(zero + 1801)
        expect(told.isEmpty && r.list.all.isEmpty, "merged at its time: it is gone and says nothing")
        r = due { _ in nil }; r.tick(zero + 1800); spin(0.2); r.tick(zero + 1801)
        expect(told == [[pr.id]], "Bitbucket could not say: it comes")
        r = due { _ in try? await Task.sleep(for: .seconds(30)); return false }; r.tick(zero + 1800); spin(0.1); r.tick(zero + 1805)
        expect(told.isEmpty, "it waits for a slow answer")
        r.tick(zero + 1810)
        expect(told == [[pr.id]], "but not longer than 10 seconds")
        r = due { _ in false }; r.closed(pr.key)
        expect(r.list.all.isEmpty, "a merge the app sees ends it at once")
        r = due { _ in false }; r.saw(open: [pr.key], now: zero); spin(0.05)
        expect(asked.isEmpty, "one that is in the lists is not asked about")
        r.saw(open: [], now: zero); r.saw(open: [], now: zero + 300); spin(0.1)
        expect(asked.count == 1 && r.list.all.count == 1, "one that left the lists is asked about once, and kept while it is open")
        answer = { _ in true }; r.saw(open: [], now: zero + 700); spin(0.1)
        expect(asked.count == 2 && r.list.all.isEmpty && told.isEmpty, "and dropped silently once it is closed")

        // A locked screen: a notification, and the notch once it is unlocked.
        r = due { _ in false }; r.set(agent, .halfHour); locked = true
        r.tick(zero + 1800); spin(0.2); r.tick(zero + 1801); r.tick(zero + 1802)
        expect(told.isEmpty && Set(posted.map(\.reminder.id)) == [pr.id, agent.id] && posted.count == 2, "locked: one notification each, and the notch stays closed: \(posted.count)")
        r.act(.done, agent); locked = false
        r.tick(zero + 1900); r.tick(zero + 1901)
        expect(told == [[pr.id]], "unlocked: the notch opens once, for the one that is left")

        // The words.
        let day = BoardFixtures.pr(7, "Clean up old logs", build: .succeeded)
        expect(ReminderLines.pullRequest(nil, now: zero).hasPrefix("It is not in") && !ReminderLines.pullRequest(day, now: zero).isEmpty, "a line for each")
        var s = SessionState(id: "t-chat", cwd: "/w", now: zero - 900)
        s.phase = .idle; s.finishedAt = zero - 480
        expect(ReminderLines.agent(s, now: zero) == "Finished 8 min ago." && ReminderLines.agent(nil, now: zero) == "The chat is closed.", "an agent that finished first says so: \(ReminderLines.agent(s, now: zero))")

        click(expect)
        print("\(checks - failures) of \(checks) reminder checks passed")
        return failures == 0 ? 0 : 1
    }

    /// The pill takes its own click: Done ends the reminder and the row under it does not open.
    private static func click(_ expect: (Bool, String) -> Void) {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let was = Reminders.shared, now = TodayFixture.clock, key = "acme/backend#103"
        defer { Reminders.shared = was }
        for size in [CGSize(width: 1232, height: 848), CGSize(width: 1032, height: 748), CGSize(width: 904, height: 568)] {
            let store = RemindersFixture.store([Reminder(kind: .pullRequest, key: key, name: "Booking slot limits", setAt: now - 60, at: now, cameAt: now)])
            Reminders.shared = store
            var opened: [String] = []
            var actions = PullRequestsActions()
            actions.open = { opened.append($0) }
            let place = Place()
            let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -30000, y: -30000), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            let host = NSHostingView(rootView: PullRequestsBoard(state: PullRequestsFixture.state("normal"), actions: actions).environment(\.dkSmall, size.width < DK.smallWidth)
                .overlayPreferenceValue(RemindPlace.self) { a in GeometryReader { g in Color.clear.onAppear { place.box = a.map { g[$0] } }.onChange(of: a.map { g[$0] }) { _, b in place.box = b } }.allowsHitTesting(false) }
                .frame(width: size.width, height: size.height))
            window.contentView = host
            window.orderBack(nil)
            func settle() { for _ in 0..<12 { host.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.03)) } }
            func press(_ x: CGFloat, _ y: CGFloat) {
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    if let e = NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: size.height - y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { window.sendEvent(e) }
                }
                settle()
            }
            settle()
            guard let box = place.box else { expect(false, "the pill has a place at \(Int(size.width))"); window.orderOut(nil); continue }
            press(box.maxX - RemindFace.doneWidth / 2, box.midY)
            expect(store.list.all.isEmpty && opened.isEmpty, "Done at \(Int(size.width)): the reminder ends, the row stays closed: \(store.list.all.count) \(opened)")
            press(box.minX - 60, box.midY)
            expect(opened == [key], "the row beside it still opens: \(opened)")
            window.orderOut(nil)
        }
    }
    private final class Place { var box: CGRect? }
}
