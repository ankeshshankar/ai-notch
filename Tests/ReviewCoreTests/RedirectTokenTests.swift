import XCTest
@testable import ReviewCore

final class RedirectTokenTests: XCTestCase {
    private let host = "api.example.org"
    private func url(_ s: String) -> URL { URL(string: s)! }
    private func hop(_ to: String, from: String = "https://api.example.org/2.0/a/diffstat", method: String = "GET", carried: String? = nil) -> URLRequest {
        var original = URLRequest(url: url("https://api.example.org/2.0/a/diffstat"))
        original.setValue("Bearer made-up", forHTTPHeaderField: "Authorization")
        original.setValue("bytes=-10", forHTTPHeaderField: "Range")
        original.httpMethod = method
        var proposed = URLRequest(url: url(to))
        proposed.httpMethod = method
        if let carried { proposed.setValue(carried, forHTTPHeaderField: "Authorization") }
        return RedirectToken.next(proposed, from: url(from), original: original, apiHost: host)
    }
    private func token(_ r: URLRequest) -> String? { r.value(forHTTPHeaderField: "Authorization") }

    func testSameHostKeepsTheToken() {
        XCTAssertEqual(token(hop("https://api.example.org/2.0/a/diffstat/x..y")), "Bearer made-up")
        XCTAssertEqual(token(hop("https://API.example.org:443/2.0/b")), "Bearer made-up")
    }

    func testAnotherHostNeverGetsIt() {
        for to in ["https://storage.example.net/log", "https://example.org/x", "https://api.example.org.evil.net/x", "https://xapi.example.org/x",
                   "https://api.example.org@evil.net/x", "https://user@api.example.org/x", "https://api.example.org:8443/x"] {
            XCTAssertNil(token(hop(to)), to)
            XCTAssertNil(token(hop(to, carried: "Bearer made-up")), "taken off again: \(to)")
        }
        // Back to the API by way of another host: that host chose the address.
        XCTAssertNil(token(hop("https://api.example.org/2.0/b", from: "https://storage.example.net/log")))
    }

    func testPlainHTTPNeverGetsIt() {
        XCTAssertNil(token(hop("http://api.example.org/2.0/b", carried: "Bearer made-up")))
        XCTAssertNil(token(hop("https://api.example.org/2.0/b", from: "http://api.example.org/2.0/a")))
    }

    func testAWriteIsNeverSentOnWithTheToken() {
        XCTAssertNil(token(hop("https://api.example.org/2.0/b", method: "POST")))
    }

    func testRangeStays() {
        XCTAssertEqual(hop("https://storage.example.net/log").value(forHTTPHeaderField: "Range"), "bytes=-10")
    }

    func testMoved() {
        let asked = url("https://api.example.org/2.0/a?x=1")
        XCTAssertFalse(RedirectToken.wasMoved(asked: asked, answered: asked))
        XCTAssertFalse(RedirectToken.wasMoved(asked: asked, answered: nil))
        XCTAssertTrue(RedirectToken.wasMoved(asked: asked, answered: url("https://api.example.org/2.0/b")))
        XCTAssertTrue(RedirectToken.wasMoved(asked: asked, answered: url("https://storage.example.net/2.0/a")))
    }
}
