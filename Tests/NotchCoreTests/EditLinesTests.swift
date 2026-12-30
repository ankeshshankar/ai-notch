import XCTest
@testable import NotchCore

final class EditLinesTests: XCTestCase {
    func testASubagentsEditIsCountedFromItsCall() throws {
        let call = try XCTUnwrap(EditLines.call(tool: "Edit", input: ["file_path": "/r/a.swift", "old_string": "a\nb\nc", "new_string": "a\nB\nc\nd"]))
        XCTAssertEqual(call.added, 2); XCTAssertEqual(call.removed, 1)
        XCTAssertTrue(EditLines.counts(call, isError: false, text: "The file /r/a.swift has been updated successfully."))
        XCTAssertFalse(EditLines.counts(call, isError: true, text: "<tool_use_error>File has not been read yet."))
        XCTAssertFalse(EditLines.counts(call, isError: false, text: "Something else"))
    }

    func testAWriteCountsOnlyWhenItMadeTheFile() throws {
        let call = try XCTUnwrap(EditLines.call(tool: "Write", input: ["file_path": "/r/a.md", "content": "one\ntwo\n"]))
        XCTAssertEqual(call.added, 2, "the last newline starts no third line")
        XCTAssertTrue(EditLines.counts(call, isError: false, text: "File created successfully at: /r/a.md"))
        XCTAssertFalse(EditLines.counts(call, isError: false, text: "The file /r/a.md has been updated successfully."), "the old text is unknown: nothing is estimated")
        XCTAssertEqual(EditLines.lines(of: "one\ntwo"), 2); XCTAssertEqual(EditLines.lines(of: ""), 0)
    }

    func testOnlyEditsAndWritesAreCalls() {
        XCTAssertNil(EditLines.call(tool: "Bash", input: ["command": "cat > /r/a <<E\nx\nE"]))
        XCTAssertNil(EditLines.call(tool: "Read", input: ["file_path": "/r/a"]))
        XCTAssertNil(EditLines.call(tool: "Write", input: ["content": "x"]))
    }

    func testResultsAreReadInBothShapes() {
        let r = EditLines.results([["type": "tool_result", "tool_use_id": "1", "content": "ok"],
                                   ["type": "tool_result", "tool_use_id": "2", "is_error": true, "content": [["type": "text", "text": "no"]]],
                                   ["type": "text", "text": "x"]])
        XCTAssertEqual(r.map(\.id), ["1", "2"]); XCTAssertEqual(r.map(\.isError), [false, true]); XCTAssertEqual(r.map(\.text), ["ok", "no"])
    }
}
