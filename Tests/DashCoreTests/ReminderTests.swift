@testable import DashCore
import Foundation
import XCTest

final class ReminderTests: XCTestCase {
    private var calendar: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Asia/Kolkata")!; return c }
    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Double { calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!.timeIntervalSince1970 }
    private func clock(_ t: Double) -> String {
        let c = calendar.dateComponents([.hour, .minute], from: Date(timeIntervalSince1970: t))
        return String(format: "%d:%02d", c.hour!, c.minute!)
    }
    private func pr(_ n: Int) -> Reminder { Reminder(kind: .pullRequest, key: "acme/backend#\(n)", name: "PR \(n)") }
    private let chat = Reminder(kind: .agent, key: "c1", name: "Parcel search")
    private func pill(_ r: Reminder?, _ now: Double) -> String? { r.map { ReminderWords.pill($0, now: now, calendar: calendar, clock: clock) } }

    func testChoices() {
        let now = at(16, 15, 40)
        XCTAssertEqual(ReminderChoice.allCases.map { $0.time(from: now, calendar: calendar) }, [at(16, 16, 10), at(16, 17, 40), at(17, 9)])
        XCTAssertEqual(ReminderChoice.tomorrow.time(from: at(31, 23, 59), calendar: calendar), calendar.date(from: DateComponents(year: 2027, month: 1, day: 1, hour: 9))!.timeIntervalSince1970)
        XCTAssertEqual(ReminderChoice.tomorrow.time(from: at(16, 0, 5), calendar: calendar), at(17, 9))
        // The clocks go back that night: it is still nine by the clock.
        var paris = Calendar(identifier: .gregorian)
        paris.timeZone = TimeZone(identifier: "Europe/Paris")!
        let eve = paris.date(from: DateComponents(year: 2026, month: 10, day: 24, hour: 18))!.timeIntervalSince1970
        XCTAssertEqual(ReminderChoice.tomorrow.time(from: eve, calendar: paris) - eve, 16 * 3600)
    }

    func testOneForEachThingAndToldOnce() {
        let now = at(16, 15, 40)
        var list = ReminderList()
        list.set(pr(1), .tomorrow, now: now, calendar: calendar)
        XCTAssertEqual(pill(list.all.first, now), "Tomorrow, 9:00")
        list.set(pr(1), .halfHour, now: now)
        list.set(chat, .twoHours, now: now)
        XCTAssertEqual(list.all.count, 2)
        XCTAssertEqual(pill(list["pullRequest:acme/backend#1"], now), "16:10")
        XCTAssertEqual(list.next, now + 1800)
        XCTAssertTrue(list.step(now: now + 1799).isEmpty)
        XCTAssertEqual(list.step(now: now + 1800).map(\.name), ["PR 1"])
        XCTAssertTrue(list.step(now: now + 1801).isEmpty, "told once")
        XCTAssertEqual(list.due.map(\.name), ["PR 1"], "it stays until something is done")
        XCTAssertEqual(pill(list.due.first, now + 3600), "Now")
        // Later is 30 minutes from the click.
        list.set(list.due[0], .halfHour, now: now + 2000)
        XCTAssertTrue(list.due.isEmpty)
        XCTAssertEqual(list.next, now + 3800)
        list.remove("pullRequest:acme/backend#1")
        XCTAssertEqual(list.all.map(\.id), ["agent:c1"])
    }

    func testAsleep() {
        var list = ReminderList()
        list.set(pr(1), .tomorrow, now: at(16, 15), calendar: calendar)
        list.set(chat, .twoHours, now: at(16, 15))
        let back = at(17, 9, 24)
        XCTAssertEqual(list.step(now: back).map(\.name), ["Parcel search", "PR 1"], "both at once, the oldest first")
        XCTAssertEqual(list.due.map { pill($0, back) }, ["From yesterday", "From 9:00"])
        XCTAssertEqual(list.due.map { ReminderWords.since($0, now: back, calendar: calendar, clock: clock) }, ["from yesterday, 17:00", "from 9:00"])
    }

    func testKept() throws {
        var list = ReminderList()
        list.set(pr(1), .halfHour, now: 1000)
        _ = list.step(now: 2800)
        list.set(chat, .twoHours, now: 1000)
        var again = try JSONDecoder().decode(ReminderList.self, from: JSONEncoder().encode(list))
        XCTAssertEqual(again, list)
        XCTAssertTrue(again.step(now: 2900).isEmpty, "a restart does not tell again")
        XCTAssertEqual(again.due.count, 1)
    }

    func testHeld() {
        var list = ReminderList([Reminder(kind: .pullRequest, key: "acme/backend#1", name: "PR 1", at: 50), Reminder(kind: .agent, key: "c1", name: "Parcel search", at: 55)])
        XCTAssertEqual(list.step(now: 60, held: ["pullRequest:acme/backend#1"]).map(\.name), ["Parcel search"])
        XCTAssertEqual(list.next, 50, "a held one is still to come")
        XCTAssertEqual(list.step(now: 70).map(\.name), ["PR 1"])
    }
}
