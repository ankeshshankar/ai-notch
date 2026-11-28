import XCTest
@testable import ReviewCore

/// When "Resolve N fixed" has nothing to resolve, the pill says why; an unconfirmed fix is its own state.
final class ResolveHoldTests: XCTestCase {
    private func card(_ id: String, posted: Int, status: FollowUpStatus? = nil) -> SuggestedComment {
        var c = SuggestedComment(id: id, severity: .shouldFix, path: "src/a.ts", line: 4, title: "Title \(id)", body: "Guard this value \(id).")
        c.postedID = posted
        c.status = status
        return c
    }

    private func replies(roots: [Int], resolved: [Int]) -> RepliesFile {
        var r = RepliesFile()
        r.myRoots = roots
        r.resolvedOnBitbucket = resolved
        return r
    }

    func testAFixWithoutASecondReadIsItsOwnState() {
        var log = ChatLog()
        log.cards = [card("c1", posted: 11), card("c2", posted: 12)]
        let note = log.applyFollowUp(FollowUp.parse(Data(#"{"verdict":"APPROVE","gate":"READY","comments":[{"id":"c1","status":"fixed","confirmed":true},{"id":"c2","status":"fixed"}]}"#.utf8))!,
                                     from: "aaaaaaaaaaaa", to: "bbbbbbbbbbbb", commits: 1, at: 1)
        XCTAssertEqual(log.cards[1].status, .unconfirmed, "not shown as unclear")
        XCTAssertEqual(FollowUpStatus.unconfirmed.badge, "Fixed, not confirmed")
        XCTAssertEqual(note.unclear, 0)
        XCTAssertEqual(note.unconfirmed, 1)
        XCTAssertEqual(note.counts, "1 fixed · 1 not confirmed")
        XCTAssertEqual(log.openFindings.shouldFix, 1, "an unconfirmed fix still counts open")
    }

    func testNothingToResolveSaysWhy() {
        // Every thread already resolved on Bitbucket.
        let all = ResolveAll.held(cards: [card("c1", posted: 11, status: .fixed)], replies: replies(roots: [11, 12], resolved: [11, 12]), followUpIsCurrent: true)
        XCTAssertEqual(all.lines, ["All your threads are resolved on Bitbucket."])

        // An unconfirmed fix, a disagreement between the two reads, and a fix found on an older commit.
        var file = replies(roots: [11, 12, 13], resolved: [])
        file.threads = [ReplyThread(id: 12, text: "Guard this value c2.", replies: [ThreadReply(id: 50, parentID: 12, author: "sam", byMe: false, text: "It cannot be null here.")])]
        file.analyses[12] = ReplyAnalysis(commentID: 12, verdict: .explained, reason: "Explains instead of changing it.", upTo: 50)
        let cards = [card("c1", posted: 11, status: .unconfirmed), card("c2", posted: 12, status: .fixed), card("c3", posted: 13, status: .fixed)]
        XCTAssertTrue(ResolveAll.items(cards: cards, replies: file, followUpIsCurrent: true).count == 1, "only c3 qualifies")
        let held = ResolveAll.held(cards: cards, replies: file, followUpIsCurrent: true)
        XCTAssertEqual(held.unconfirmed, 1)
        XCTAssertEqual(held.disagree, 1)
        let older = ResolveAll.held(cards: cards, replies: file, followUpIsCurrent: false)
        XCTAssertEqual(older.olderHead, 3)
        XCTAssertEqual(older.lines.last, "3 found fixed on an older commit: run a follow-up on this one.")
        XCTAssertEqual(ResolveAll.held(cards: [card("c1", posted: 11, status: .stillOpen)], replies: replies(roots: [11], resolved: []), followUpIsCurrent: true).lines,
                       ["No open thread of yours is found fixed."])
    }
}
