import XCTest
@testable import NotchCore

final class CommandPlainTests: XCTestCase {
    func testKeyMatchesTheProcessListsFormOfTheCommand() {
        let raw = "  npm run dev  \n\n  echo done "
        XCTAssertEqual(CommandPlain.normalize(raw), "npm run dev \u{23CE} echo done")
        XCTAssertEqual(CommandPlain.key(command: raw), CommandPlain.key(command: CommandPlain.normalize(raw)), "normalizing twice changes nothing")
        XCTAssertNotEqual(CommandPlain.key(command: "npm run dev"), CommandPlain.key(command: "npm run build"))
    }

    func testTheDescriptionIsCleanedWordByWord() {
        XCTAssertEqual(CommandPlain.clean("start the Expo dev server"), "Start the Expo dev server")
        let dirty = CommandPlain.clean("Call https://user:hunter2@host.example/x with TOKEN=abc123 and key AKIAABCDEFGH1234567 to ~/secrets/file -H")
        XCTAssertEqual(dirty, "Call with and key to")
        XCTAssertNil(CommandPlain.clean("ok"))
        XCTAssertNil(CommandPlain.clean("https://a.b/c"))
        XCTAssertLessThanOrEqual(CommandPlain.clean(String(repeating: "word ", count: 60))!.count, 80)
    }

    func testANoteIsFoundByItsCommandAndHoldsNoCommandText() throws {
        let note = try XCTUnwrap(CommandPlain.note(command: "sleep 600 && echo SECRET=1", description: "Wait ten minutes", at: 5))
        XCTAssertFalse(note.key.contains("SECRET"))
        XCTAssertEqual(CommandPlain.lookup(command: "sleep 600 && echo SECRET=1", in: [note]), "Wait ten minutes")
        XCTAssertNil(CommandPlain.lookup(command: "sleep 601", in: [note]))
        XCTAssertNil(CommandPlain.note(command: "ls", description: nil, at: 1))
        let many = (0..<60).reduce([CommandNote]()) { CommandPlain.adding(CommandNote(key: "k\($1)", text: "t", at: Double($1)), to: $0) }
        XCTAssertEqual(many.count, CommandPlain.keep)
    }

    func testKnownToolsGetAPlainLineAndNothingElseDoes() {
        XCTAssertEqual(CommandPlain.known(argv: ["/usr/local/bin/mongod", "--dbpath", "/x/secret"], folder: nil), "Local MongoDB")
        XCTAssertEqual(CommandPlain.known(argv: ["node", "/w/node_modules/.bin/expo", "start", "--port", "8081"], folder: "mobile"), "Expo dev server (mobile)")
        XCTAssertEqual(CommandPlain.known(argv: ["node", "dist/main"], folder: nil), "Local Node server")
        XCTAssertEqual(CommandPlain.known(argv: ["ssh", "-N", "-L", "27018:db.internal:27017", "user@bastion"], folder: nil), "SSH tunnel on :27018")
        XCTAssertEqual(CommandPlain.known(argv: ["ssh", "host"], folder: nil), "SSH connection")
        XCTAssertNil(CommandPlain.known(argv: ["python3", "serve.py", "--password", "x"], folder: nil))
        // No argument value ever reaches the line.
        let line = CommandPlain.known(argv: ["ssh", "-L", "27018:db.internal:27017", "--token=abc", "me@host"], folder: nil)!
        XCTAssertFalse(line.contains("db.internal")); XCTAssertFalse(line.contains("abc")); XCTAssertFalse(line.contains("me@"))
    }

    func testNotesCanBeReadFromATranscriptTail() {
        let line = #"{"type":"assistant","message":{"content":[{"type":"text","text":"x"},{"type":"tool_use","name":"Bash","input":{"command":"npm run dev","description":"Start the dev server","run_in_background":true}}]}}"#
        let other = #"{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Read","input":{"file_path":"/a"}}]}}"#
        let notes = TranscriptNotes.notes(inTail: "garbage\n" + other + "\n" + line + "\n")
        XCTAssertEqual(notes.count, 1)
        XCTAssertEqual(CommandPlain.lookup(command: "npm run dev", in: notes), "Start the dev server")
    }
}
