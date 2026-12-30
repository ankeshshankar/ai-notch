import XCTest
@testable import NotchCore

/// A question's options and what Claude wrote about them: read by any version of the hook and the app, and never part of the answer.
final class QuestionTests: XCTestCase {
    private typealias Question = ApprovalRequest.Question
    /// The question as the version before descriptions read and wrote it.
    private struct OldQuestion: Codable, Equatable { var text: String; var header: String?; var options: [String]; var multiSelect: Bool }

    private func input(_ options: [[String: Any]], text: String = "Which one?") -> [String: Any] {
        ["questions": [["question": text, "header": "Choice", "multiSelect": false, "options": options]]]
    }
    private func sorted<T: Encodable>(_ value: T) throws -> String {
        let encoder = JSONEncoder(); encoder.outputFormatting = .sortedKeys
        return String(decoding: try encoder.encode(value), as: UTF8.self)
    }

    func testTheHookKeepsWhatClaudeWroteAboutEachOption() throws {
        let q = try XCTUnwrap(Question.parse(toolInput: input([["label": "A", "description": "  Fast,\n but  costly "], ["label": "B"], ["label": "C", "description": "Slow"]]))?.first)
        XCTAssertEqual(q.options, ["A", "B", "C"])
        XCTAssertEqual(q.descriptions, ["Fast, but costly", "", "Slow"])
        XCTAssertEqual(q.description(of: "A"), "Fast, but costly")
        XCTAssertNil(q.description(of: "B"))
        XCTAssertNil(q.description(of: "not offered"))
    }

    func testAnOptionWithoutALabelShiftsNothing() throws {
        let q = try XCTUnwrap(Question.parse(toolInput: input([["description": "lost"], ["label": "A", "description": "first"], ["label": "B", "description": "second"]]))?.first)
        XCTAssertEqual(q.description(of: "A"), "first")
        XCTAssertEqual(q.description(of: "B"), "second")
    }

    func testALongDescriptionIsCutAndNeverDropsTheQuestion() throws {
        let options = (0..<6).map { ["label": "Option \($0)", "description": String(repeating: "\u{1F600} word ", count: 5_000)] }
        let q = try XCTUnwrap(Question.parse(toolInput: input(options))?.first)
        XCTAssertTrue(q.descriptions!.allSatisfy { $0.count <= Question.maxDescription && $0.hasSuffix("\u{2026}") })
        let request = ApprovalRequest(id: "1", session: "s", agent: nil, agentType: nil, tool: "AskUserQuestion", server: nil, detail: "", sessionRules: [], since: 1, questions: Array(repeating: q, count: 4))
        XCTAssertLessThan(try JSONEncoder().encode(request).count, ApprovalSocket.maxLine / 2)
    }

    func testWithoutDescriptionsNothingIsWrittenDifferently() throws {
        let q = try XCTUnwrap(Question.parse(toolInput: input([["label": "A"], ["label": "B", "description": " "]]))?.first)
        XCTAssertNil(q.descriptions)
        XCTAssertEqual(try sorted(q), try sorted(OldQuestion(text: "Which one?", header: "Choice", options: ["A", "B"], multiSelect: false)))
    }

    func testBothVersionsReadEachOther() throws {
        let old = OldQuestion(text: "Which one?", header: nil, options: ["A", "B"], multiSelect: true)
        XCTAssertEqual(try JSONDecoder().decode(Question.self, from: JSONEncoder().encode(old)), Question(text: "Which one?", header: nil, options: ["A", "B"], multiSelect: true))
        let new = Question(text: "Which one?", header: nil, options: ["A", "B"], descriptions: ["x", "y"], multiSelect: true)
        XCTAssertEqual(try JSONDecoder().decode(OldQuestion.self, from: JSONEncoder().encode(new)), old)
        XCTAssertEqual(try JSONDecoder().decode(Question.self, from: JSONEncoder().encode(new)), new)
        // A field another version writes differently loses the descriptions, never the question.
        let odd = Data(#"{"text":"Which one?","options":["A","B"],"descriptions":{"A":"x"}}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(Question.self, from: odd), Question(text: "Which one?", header: nil, options: ["A", "B"]))
        XCTAssertNil(Question(text: "?", header: nil, options: ["A", "B"], descriptions: ["only one"]).description(of: "A"))
    }

    func testTheAnswerIsOnlyALabelThatWasOffered() {
        let q = Question(text: "Which one?", header: nil, options: ["A", "B"], descriptions: ["first", "second"])
        XCTAssertEqual(Question.answers(picks: [["A"]], for: [q]), ["Which one?": "A"])
        XCTAssertNil(Question.answers(picks: [["first"]], for: [q]))
    }
}
