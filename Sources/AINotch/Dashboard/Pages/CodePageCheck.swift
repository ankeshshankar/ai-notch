import AppKit
import NotchCore
import SwiftUI

// `AINotch --code-page-check`: the Code page. Its sums on numbers added up by hand,
// a window for every day, and in a real window nobody sees: the day under the pointer, the chosen one and the keys.
@MainActor
enum CodePageCheck {
    typealias F = CodePageFixture
    typealias Say = (Bool, String) -> Void

    static func run() -> Int32 {
        var checks = 0, failures = 0
        func expect(_ ok: Bool, _ what: String) { checks += 1; if !ok { failures += 1; print("FAIL \(what)") } }
        sums(expect); temporary(expect); same(expect); search(expect); picture(expect); words(expect); live(expect)
        print("code-page-check: \(checks - failures)/\(checks) passed")
        return failures == 0 ? 0 : 1
    }

    private static func day(_ back: Int) -> String { UsageScanner.day(of: Calendar.current.date(byAdding: .day, value: -back, to: Date(timeIntervalSince1970: F.clock))!.timeIntervalSince1970) }
    private static func t(_ added: Int, _ removed: Int, _ files: Int = 1) -> LineTally { LineTally(added: added, removed: removed, files: files) }

    // MARK: Numbers

    private static func sums(_ expect: Say) {
        let a = "/w/atlas-app", b = "/w/ai-notch"
        let lines = [day(0): [a: t(10, 1), b: t(20, 2), "": t(999, 9)], day(29): [a: t(100, 10, 3)], day(30): [a: t(1000, 100, 5)], day(300): [b: t(5, 5)]]
        let git = [a: [day(0): t(7, 3), day(29): t(50, 4), day(30): t(3000, 0)], b: [day(3): t(1, 1)], "/w/other": [day(0): t(2, 0)]]
        let c = CodeCount(lines: lines, git: git, now: F.clock)
        expect(c.wrote(on: day(0)) == t(30, 3, 2), "a day: both repositories, without the file outside any")
        expect(c.wrote(since: c.monthStart) == t(130, 13, 5), "30 days: today and the 29 before it: \(c.wrote(since: c.monthStart))")
        expect(c.wrote(since: nil) == t(1135, 118, 11), "all on record")
        expect(c.outside(since: c.monthStart) == t(999, 9) && c.outside(since: "9999") == LineTally(), "and what is outside any, by itself")
        expect(c.committed(on: day(0)) == t(9, 3, 2) && c.committed(since: c.monthStart) == t(60, 8, 4), "git, every repository that was read")
        expect(c.firstDay == day(300), "the first day")
        let r = c.repos(since: c.monthStart)
        expect(r == [.init(root: a, wrote: t(110, 11, 4), git: t(57, 7, 2)), .init(root: b, wrote: t(20, 2), git: t(1, 1))], "by repository, the most first: \(r)")
        expect(c.repos(on: day(0)).map(\.root) == [b, a] && CodeCount(lines: lines, git: [:], now: F.clock).repos(on: day(0)).allSatisfy { $0.git == nil }, "of a day; git is unknown until it is read")
        expect(c.days.count > 25 * 7 && c.days.count <= 26 * 7 && c.days.last == day(0) && Set(c.days).count == c.days.count, "26 weeks, every day once, today last")
        expect(UsageScanner.date(of: c.days[0]).map { Calendar.current.component(.weekday, from: $0) } == 2, "from a Monday")
        expect(CodeCount.level(0, most: 9) == 0 && CodeCount.level(9, most: 9) == 1 && CodeCount.level(1, most: 9999) > 0.05, "levels")
        // A git with no commits in the time is known; one that was not read is not.
        let s = CodePageState.make(.init(lines: [day(0): [a: t(1, 0)]], git: [a: [:]], now: F.clock)), u = CodePageState.make(.init(lines: [day(0): [a: t(1, 0)]], now: F.clock))
        expect(s.repos.first?.git == LineTally() && s.gitMonth == LineTally() && u.repos.first?.git == nil && u.gitMonth == nil && u.days.last?.git == nil, "nothing in git is not the same as not read")
    }

    /// Work in a temporary folder is outside any repository, also when git is there: in no list and no sum but that one.
    private static func temporary(_ expect: Say) {
        let a = "/w/atlas-app", temp = "/private/tmp/try-one"
        let lines = [day(0): [a: t(10, 1), temp: t(300, 30, 3), "/var/tmp/try-three": t(200, 20, 1), "": t(7, 2)], day(3): ["/tmp/try-two": t(60, 6)]]
        let s = CodePageState.make(.init(lines: lines, git: [a: [day(0): t(9, 9)], temp: [day(0): t(800, 0)]], now: F.clock))
        expect(s.repos.map(\.id) == [a] && s.month == t(10, 1) && s.ever == t(10, 1), "temporary folders are no repositories: \(s.repos.map(\.id)), \(s.month)")
        expect(s.gitMonth == t(9, 9), "nor are their commits counted: \(s.gitMonth ?? LineTally())")
        expect(SessionStore.repositories(lines) == [a], "and git is asked in none of them: \(SessionStore.repositories(lines))")
        expect(s.outside == t(567, 58, 6) && s.month.added + s.outside.added == UsageLines.read(lines, from: day(29), to: day(0)).added, "their lines are outside any, so it is still Usage's number: \(s.outside)")
        expect((s.byDay[day(3)] ?? []).isEmpty && s.days.first { $0.id == day(3) }?.wrote == LineTally(), "a day with nothing else has no window lit")
        expect(CodeWords(state: s).outside == "\(567.formatted()) more outside any repository", "and the line says so: \(CodeWords(state: s).outside ?? "nothing")")
        let many = F.state("many")
        expect(many.repos.count == F.state("normal").repos.count + 24 && !many.repos.contains { ActingRepo.isNoise($0.id) }, "among many repositories too: \(many.repos.count)")
    }

    /// The page and the count behind it on the same lines.
    private static func same(_ expect: Say) {
        for name in F.names {
            let i = F.input(name), s = CodePageState.make(i), c = CodeCount(lines: i.lines, git: i.git, now: i.now)
            expect(s.month == c.wrote(since: c.monthStart) && s.ever == c.wrote(since: nil) && (s.gitMonth ?? LineTally()) == c.committed(since: c.monthStart), "\(name): 30 days, all and git as in the notch")
            expect(s.days.map(\.id) == c.days && s.days.allSatisfy { $0.wrote == c.wrote(on: $0.id) && ($0.git ?? LineTally()) == c.committed(on: $0.id) }, "\(name): every day as in the notch")
            expect(s.repos.reduce(into: LineTally()) { $0.add($1.wrote) } == s.month, "\(name): the repositories add up to the 30 days")
            expect(s.days.allSatisfy { d in (s.byDay[d.id] ?? []).reduce(into: LineTally()) { $0.add($1.wrote) } == d.wrote }, "\(name): and a day's to the day")
            expect(s.month.added + s.outside.added == UsageLines.read(i.lines, from: c.monthStart, to: day(0)).added, "\(name): with the lines outside any repository it is Usage's number")
            expect(s.months.reduce(0) { $0 + $1.added } == s.days.reduce(0) { $0 + $1.wrote.added } && s.months.reduce(0) { $0 + $1.weeks } == 26, "\(name): and the houses to the 26 weeks")
        }
        expect(F.state("reading").source == .reading && F.state("empty").source == .ready && F.state("empty").isEmpty, "not read yet is not the same as nothing")
    }

    private static func search(_ expect: Say) {
        let all = F.state("normal"), s = F.state("normal", query: "atlas"), one = F.state("normal", query: "atlas-api")
        expect(s.repos.map(\.name).sorted() == ["Atlas API", "Atlas app"] && one.repos.map(\.name) == ["Atlas API"], "the repositories that match: \(s.repos.map(\.name))")
        expect(s.month.added == all.repos.filter { $0.name.hasPrefix("Atlas") }.reduce(0) { $0 + $1.wrote.added } && s.ever.added < all.ever.added, "the whole page counts only them")
        expect(s.gitMonth?.added == s.repos.reduce(0) { $0 + ($1.git?.added ?? 0) }, "git too")
        let none = F.state("normal", query: "zzz")
        expect(none.isEmpty && none.source == .ready && CodeWords(state: none).headline.contains("zzz"), "a search without a match says so")
        expect(F.state("normal", query: "  ") == all, "a search of spaces is none")
    }

    // MARK: The picture

    private static func picture(_ expect: Say) {
        let s = F.state("normal")
        for (w, h) in [(980.0, 620.0), (980, 700), (1100, 760), (1240, 800), (1440, 900), (1920, 1080), (2560, 1440)] {
            let room = PageRoom(CGSize(width: w, height: h)), at = CodePlace(room), set = CodeHouses(s, place: at), frames = s.days.indices.map { set.frame($0) }, size = "\(Int(w))x\(Int(h))"
            expect(frames.allSatisfy { $0 != nil }, "\(size): a window for every day")
            let all = frames.compactMap { $0 }
            expect(all.allSatisfy { f in f.width >= 12 && f.height >= 11 && set.all.contains { f.minX >= $0.left && f.maxX <= $0.left + $0.width } && f.minY > set.eaves && f.maxY < at.floor }, "\(size): in a house, and large enough to point at")
            expect(all.indices.allSatisfy { i in all.indices.allSatisfy { k in i == k || !all[i].intersects(all[k]) } }, "\(size): no window on another")
            expect(all.enumerated().allSatisfy { i, f in set.day(at: CGPoint(x: f.midX, y: f.midY)) == i && set.day(at: CGPoint(x: f.minX + 1, y: f.maxY - 1)) == i }, "\(size): a point in a window is its day")
            expect(set.day(at: CGPoint(x: at.x0 - 20, y: at.floor - 40)) == nil && set.day(at: CGPoint(x: all[0].midX, y: set.eaves - 30)) == nil, "\(size): beside and over the houses is no day")
            expect(abs(set.all.last!.left + set.all.last!.width - at.x1) < 0.5, "\(size): the street ends where the lists end")
            expect(set.eaves - set.roof > DK.bar + room.pick(14, 6) + room.pick(76, 60), "\(size): the roofs stand under the headline: \(set.eaves - set.roof)")
            expect(room.h - at.ground > 200, "\(size): the lists have room: \(room.h - at.ground)")
        }
    }

    private static func words(_ expect: Say) {
        let s = F.state("normal"), w = CodeWords(state: s)
        expect(w.headline == "\(s.month.added.formatted()) lines in 30 days", w.headline)
        expect(w.line.contains("Claude Code") && w.line.contains(s.gitMonth!.added.formatted()), w.line)
        expect(!CodeWords(state: F.state("nogit")).line.contains("Git"), "no word of git when it was not read")
        expect(CodeWords(state: F.state("quiet")).headline == "0 lines in 30 days" && CodeWords(state: F.state("quiet")).line == "Claude Code changed nothing in that time.", "a quiet month: \(CodeWords(state: F.state("quiet")).line)")
        expect(s.outside.added > 0 && w.outside == "\(s.outside.added.formatted()) more outside any repository" && w.outsideHelp.contains((s.month.added + s.outside.added).formatted()), "lines outside any repository: \(w.outside ?? "none")")
        let alone = CodePageState.make(.init(lines: [day(0): ["": t(1, 0)]], now: F.clock))
        expect(CodeWords(state: alone).outside == "1 line outside any repository" && CodeWords(state: F.state("first")).outside == nil && CodeWords(state: F.state("normal", query: "atlas")).outside == nil, "alone it is not more; none, or a search, says nothing")
        expect(CodeWords.covers.contains("Claude Code") && CodeWords.covers.contains("Codex") && CodeWords.about.hasPrefix(CodeCount.about), "the page says which tools are counted")
        expect(CodeWords.short(9999) == 9999.formatted() && CodeWords.short(48_211) == "48.2K" && CodeWords.sum(t(1204, 22)) == "+\(1204.formatted()) \u{2212}22", "numbers in words")
        expect(CodeWords.day(.init(id: "x")) == "No edits" && CodeWords.day(.init(id: "x", wrote: t(5, 1, 1))) == "+5 \u{2212}1 \u{00B7} 1 edit", "a day in words")
    }

    // MARK: In a window

    private static func live(_ expect: Say) {
        PagesLiveCheck.begin()
        NSApplication.shared.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(true), with: "AXEnhancedUserInterface")
        let s = F.state("normal"), size = CGSize(width: 1440, height: 900)
        var opened = 0
        func open() -> PagesLiveCheck.Stage { .init(CodeBoard(state: s, usage: { opened += 1 }).padding(.top, DK.bar), size) }
        var stage = open()
        defer { stage.close() }
        stage.settle()
        // Beside the headline, where nothing can be pressed.
        let away = CGPoint(x: 800, y: 140)
        let set = CodeHouses(s, place: CodePlace(PageRoom(size))), busy = s.days.indices.dropLast(3).last { s.byDay[s.days[$0].id]?.count ?? 0 > 2 }!, quiet = s.days.indices.dropLast(3).last { s.days[$0].wrote.isEmpty }!
        func heading(_ text: String) -> Bool { stage.tree().contains { ($0.label + $0.value).contains(text) && $0.frame.minY > set.place.floor } }
        func at(_ i: Int) -> CGPoint { let f = set.frame(i)!; return CGPoint(x: f.midX, y: f.midY) }
        stage.move(away); stage.click(away)  // the first click in a window goes to the window
        expect(heading("Today") && !heading(s.days[busy].title), "today's repositories at first")
        expect(heading(CodeWords(state: s).outside!), "and over the repositories what is outside any")
        expect(s.today!.wrote.isEmpty && heading(s.lastDay!.title) && s.byDay[s.lastDay!.id]!.allSatisfy { r in stage.tree().contains { $0.label == r.name && $0.value == CodeWords.spoken(r.wrote, git: r.git) } }, "before today's first edit, the last day that had some")
        // Opened under the user's own moving pointer, a window now and then hears no pointer for as long as it lives. A new one does;
        // a page that does not follow the pointer fails in each of them.
        for _ in 0..<2 {
            stage.move(at(busy)) { heading(s.days[busy].title) }
            if heading(s.days[busy].title) { break }
            stage.close(); stage = open(); stage.settle(); stage.move(away); stage.click(away)
        }
        stage.move(at(busy)) { heading(s.days[busy].title) }
        expect(heading(s.days[busy].title) && s.byDay[s.days[busy].id]!.allSatisfy { r in stage.tree().contains { $0.label == r.name && $0.value == CodeWords.spoken(r.wrote, git: r.git) } }, "the day under the pointer, with its repositories")
        stage.move(at(quiet)) { heading("Claude Code changed nothing that day.") }
        expect(heading("Claude Code changed nothing that day."), "a day without edits says so")
        expect(!heading("the last day with edits"), "and only that, not another day's list")
        stage.move(away)
        expect(heading("Today"), "without the pointer it is today again")
        stage.move(at(busy)); stage.click(at(busy)); stage.move(away)
        expect(heading(s.days[busy].title) && stage.find("AXButton", "Back to today") != nil, "a chosen day stays")
        if let back = stage.find("AXButton", "Back to today") { stage.click(CGPoint(x: back.frame.midX, y: back.frame.midY)) }
        expect(heading("Today") && stage.find("AXButton", "Back to today") == nil, "Back to today lets it go")
        // VoiceOver has a button for each day with edits.
        expect(stage.find("AXButton", s.days[busy].full) != nil && stage.find("AXButton", s.days[quiet].full) == nil, "VoiceOver finds the days with edits by name")
        if let link = stage.tree().first(where: { $0.label.hasPrefix("Tokens and cost") }) { stage.click(CGPoint(x: link.frame.minX + 20, y: link.frame.midY)) }
        expect(opened == 1, "Tokens and cost opens Usage: \(opened)")
        // The keys: into the picture with Tab, a week back, up a day, choose, let go.
        for _ in 0..<6 where !heading(s.days[s.days.count - 8].title) { stage.press(48, "\t"); stage.press(123, "\u{F702}", [.numericPad, .function]) }
        expect(heading(s.days[s.days.count - 8].title), "the left arrow is a week back")
        stage.up()
        expect(heading(s.days[s.days.count - 9].title), "up is the day before")
        stage.enter()
        expect(stage.find("AXButton", "Back to today") != nil, "Return keeps it")
        stage.escape()
        expect(stage.find("AXButton", "Back to today") == nil, "Escape lets it go")
        // With more repositories than fit, what is outside any is still in view before anything is scrolled.
        let many = F.state("many"), words = CodeWords(state: many).outside!
        for size in [CGSize(width: 1658, height: 935), CGSize(width: 980, height: 620)] {
            let stage = PagesLiveCheck.Stage(CodeBoard(state: many, usage: {}).padding(.top, DK.bar), size), name = "\(Int(size.width))x\(Int(size.height))"
            defer { stage.close() }
            stage.settle()
            let tree = stage.tree(), line = tree.first { ($0.label + $0.value).contains(words) }?.frame, last = tree.first { $0.label == many.repos.last!.name && $0.frame.minX < size.width / 2 }?.frame
            guard let list = stage.lists.filter({ v in line.map { v.frame.minX <= $0.midX && $0.midX <= v.frame.maxX } ?? false }).max(by: { $0.frame.height < $1.frame.height })?.frame else { expect(false, "\(name): the line and its list are there"); continue }
            expect(last.map { $0.minY > list.maxY } ?? true, "\(name): there are more repositories than fit")
            expect(line!.minY >= list.minY && line!.maxY <= list.maxY - 20 && line!.width > 120, "\(name): \"\(words)\" is in view: \(line!) in \(list)")
        }
    }
}
