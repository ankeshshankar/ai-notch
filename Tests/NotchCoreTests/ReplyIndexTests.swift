import XCTest
@testable import NotchCore

final class ReplyIndexTests: XCTestCase {
    func testAKeyStaysTheSameAndTakesSixBytes() {
        let key = ReplyIndex.key(message: "msg_1", request: "req_1")
        // It is in every ledger written: a change here would make each reply look new.
        XCTAssertEqual(key, 0x54693b8ad4a)
        XCTAssertNotEqual(key, ReplyIndex.key(message: "msg_1", request: "req_2"))
        XCTAssertNotEqual(key, ReplyIndex.key(message: "msg_1", request: nil))
        XCTAssertNotEqual(ReplyIndex.key(message: "ab", request: "c"), ReplyIndex.key(message: "a", request: "bc"))
        var data: Data?
        let keys = [key, 0, 0xffff_ffff_ffff]
        for k in keys { ReplyIndex.append(k, to: &data) }
        XCTAssertEqual(data?.count, 18)
        XCTAssertEqual(ReplyIndex.keys(data ?? Data()), keys)
        XCTAssertEqual(ReplyIndex.keys((data ?? Data()).suffix(6)), [keys[2]])
    }

    func testTheFileThatBeganFirstCountsAReply() {
        func rank(_ began: Double, _ isAgent: Bool, _ made: Double, _ path: String) -> ReplyIndex.Rank { .init(began: began, isAgent: isAgent, made: made, path: path) }
        XCTAssertLessThan(rank(1, true, 9, "z"), rank(2, false, 1, "a"))
        XCTAssertLessThan(rank(1, false, 9, "z"), rank(1, true, 1, "a"))
        XCTAssertLessThan(rank(1, true, 1, "z"), rank(1, true, 2, "a"))
        XCTAssertLessThan(rank(1, true, 1, "a"), rank(1, true, 1, "b"))
    }

    func testAFileFreesOnlyWhatItCounts() {
        var index = ReplyIndex()
        index.set(1, .file("a")); index.set(2, .file("b")); index.set(3, .archive)
        index.release([1, 2, 3], of: "a")
        XCTAssertNil(index.owner(of: 1))
        XCTAssertEqual(index.owner(of: 2), .file("b"))
        XCTAssertEqual(index.owner(of: 3), .archive)
        index.release([1, 2, 3], of: "never read")
        index.release([2, 3], of: nil)
        XCTAssertEqual(index.owner(of: 2), .file("b"))
        XCTAssertNil(index.owner(of: 3))
        XCTAssertEqual(index.count, 1)
    }
}
