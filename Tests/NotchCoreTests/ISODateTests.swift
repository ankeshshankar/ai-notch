import XCTest
@testable import NotchCore

/// The shared reader gives the very numbers the formatter it replaces gave: they are kept in the usage ledger.
final class ISODateTests: XCTestCase {
    private static func old(_ text: String) -> Double? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return (f.date(from: text) ?? ISO8601DateFormatter().date(from: text))?.timeIntervalSince1970
    }

    func testEveryMillisecondIsTheSameNumber() {
        for start in ["2026-12-30T09:15:02", "2025-02-28T23:59:59", "2024-02-29T00:00:00"] {
            for ms in 0 ..< 1000 {
                let text = "\(start).\(String(format: "%03d", ms))Z"
                XCTAssertEqual(ISODate.seconds(text), Self.old(text), text)
                XCTAssertEqual(ISODate.exact(text)?.timeIntervalSince1970, Self.old(text), text)
            }
        }
    }

    func testZonesAndNoFraction() {
        for text in ["2026-12-30T09:15:02Z", "2026-12-30T14:45:02+05:30", "2026-12-30T14:45:02.250+05:30", "2026-12-30T04:15:02-05:00",
                     "2026-12-30T09:15:02+00:00", "2026-12-30T09:15:02.5Z"] {
            XCTAssertNotNil(ISODate.seconds(text), text)
            XCTAssertEqual(ISODate.seconds(text), Self.old(text), text)
        }
        XCTAssertNil(ISODate.exact("2026-12-30T09:15:02Z"))
    }

    /// Bitbucket and Claude's usage answer write six digits; the rest after the milliseconds is cut off, as before.
    func testSixDigits() {
        for text in ["2026-10-09T08:20:00.603518+00:00", "2026-10-09T08:20:00.603999+00:00", "2026-10-09T08:20:00.999918Z", "2026-10-09T08:20:00.000001Z"] {
            XCTAssertNotNil(ISODate.seconds(text), text)
            XCTAssertEqual(ISODate.seconds(text), Self.old(text), text)
            XCTAssertEqual(ISODate.seconds(text)?.rounded(.down), Self.old("2026-10-09T08:20:00Z"), text)
        }
    }

    func testWhatIsNoTime() {
        for text in ["", "yesterday", "2026-12-30", "09:15:02Z", "2026-13-40T09:15:02Z", "1791534000"] {
            XCTAssertNil(ISODate.seconds(text), text)
            XCTAssertNil(Self.old(text), text)
        }
        XCTAssertNil(ISODate.seconds(nil))
    }

    func testManyThreadsAtOnce() {
        let texts = (0 ..< 200).map { String(format: "2026-12-30T09:%02d:%02d.%03dZ", $0 % 60, ($0 * 7) % 60, ($0 * 31) % 1000) }
        let wanted = texts.map(Self.old)
        let lock = NSLock()
        nonisolated(unsafe) var wrong = 0
        DispatchQueue.concurrentPerform(iterations: 16) { _ in
            var bad = 0
            for _ in 0 ..< 50 { for (i, text) in texts.enumerated() where ISODate.seconds(text) != wanted[i] { bad += 1 } }
            lock.withLock { wrong += bad }
        }
        XCTAssertEqual(wrong, 0)
    }
}
