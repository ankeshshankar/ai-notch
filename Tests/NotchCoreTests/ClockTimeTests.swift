import XCTest
@testable import NotchCore

final class ClockTimeTests: XCTestCase {
    private let utc: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }()
    /// Tue 14 Nov 2023, 10:13 PM UTC.
    private let now = 1_700_000_000.0
    private func plain(_ s: String) -> String { s.replacingOccurrences(of: "\u{00A0}", with: " ") }

    func testAlwaysTwelveHoursWithTheHalf() {
        let midnight = now - 22 * 3600 - 13 * 60 - 20
        XCTAssertEqual([0, 0.5, 11.75, 12, 13, 23].map { plain(ClockTime.at(midnight + $0 * 3600, calendar: utc)) },
                       ["12:00 AM", "12:30 AM", "11:45 AM", "12:00 PM", "1:00 PM", "11:00 PM"])
        XCTAssertEqual([0, 9, 12, 18, 24].map { plain(ClockTime.hour($0)) }, ["12 AM", "9 AM", "12 PM", "6 PM", "12 AM"])
    }

    func testDayAndSpan() {
        XCTAssertEqual(plain(ClockTime.day(now, now: now, calendar: utc)), "10:13 PM")
        XCTAssertEqual(plain(ClockTime.day(now + 2 * 86_400, now: now, calendar: utc)), "Thu 10:13 PM")
        XCTAssertEqual(plain(ClockTime.day(now - 30 * 86_400, now: now, calendar: utc)), "15 Oct, 10:13 PM")
        XCTAssertEqual(plain(ClockTime.span(now - 600, now, calendar: utc)), "10:03 to 10:13 PM")
        XCTAssertEqual(plain(ClockTime.span(now - 12 * 3600, now, calendar: utc)), "10:13 AM to 10:13 PM")
        XCTAssertEqual(plain(ClockTime.span(now, nil, calendar: utc)), "10:13 PM to now")
    }
}
