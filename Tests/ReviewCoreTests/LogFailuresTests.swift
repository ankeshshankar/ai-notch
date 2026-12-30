import XCTest
@testable import ReviewCore

/// The logs are what the runners really print, for made-up tests.
final class LogFailuresTests: XCTestCase {
    private func read(_ text: String) -> (LogFailures, [String]) {
        let lines = text.components(separatedBy: "\n"), found = LogFailures(lines)
        return (found, found.lines(of: lines))
    }

    private let passed = """
      P0: Sample feed
        \u{2714} P0: returns 404 error when item 0 is not found
        \u{2714} P0: returns 404 error when item 1 is not found
        \u{2714} P0: returns 404 error when item 2 is not found
        GET /samples
          1) returns the list for a member

    """

    // MARK: Mocha

    func testMochaNamesTheTestAndItsErrorNotThePassingOnes() {
        let (f, lines) = read(passed + """


          3 passing (3ms)
          1 failing

          1) P0: Sample feed
               GET /samples
                 returns the list for a member:

              AssertionError [ERR_ASSERTION]: Expected values to be strictly equal:

        500 !== 200

              + expected - actual

              -500
              +200
              
              at Context.<anonymous> (m.test.js:3:79)
              at process.processImmediate (node:internal/timers:504:21)


        """)
        XCTAssertEqual(f.failed, 1)
        XCTAssertEqual(f.names, ["P0: Sample feed \u{203A} GET /samples \u{203A} returns the list for a member"])
        XCTAssertEqual(lines, ["AssertionError [ERR_ASSERTION]: Expected values to be strictly equal:", "500 !== 200"])
        XCTAssertFalse(f.unnamed)
    }

    func testMochaEveryShapeOfAFailure() {
        let (f, lines) = read("""
          4 passing (3ms)
          4 failing

          1) root one:

              AssertionError [ERR_ASSERTION]: Expected values to be strictly deep-equal:
        + actual - expected

          {
        +   a: 1
        -   a: 2
          }

              + expected - actual

              at Context.<anonymous> (m.test.js:5:27)

          2) P0: Sample feed
               GET /samples
                 returns the list for a member:

              AssertionError [ERR_ASSERTION]: Expected values to be strictly equal:

        500 !== 200

              at Context.<anonymous> (m.test.js:3:79)

          3) P0: Sample feed
               GET /samples
                 sorts by date: newest first:
             TypeError: Cannot read properties of undefined (reading 'id')
              at Context.<anonymous> (m.test.js:3:147)

          4) P0: Sample hooks
               "before all" hook for "x":
             Error: connect ECONNREFUSED 127.0.0.1:5432
              at Context.<anonymous> (m.test.js:4:53)

        """)
        XCTAssertEqual(f.count, 4)
        XCTAssertEqual(f.names, ["root one", "P0: Sample feed \u{203A} GET /samples \u{203A} returns the list for a member",
                                 "P0: Sample feed \u{203A} GET /samples \u{203A} sorts by date: newest first", "P0: Sample hooks \u{203A} \"before all\" hook for \"x\""])
        XCTAssertEqual(f.tests.map(\.errors.first), ["AssertionError [ERR_ASSERTION]: Expected values to be strictly deep-equal:", "AssertionError [ERR_ASSERTION]: Expected values to be strictly equal:",
                                                     "TypeError: Cannot read properties of undefined (reading 'id')", "Error: connect ECONNREFUSED 127.0.0.1:5432"])
        XCTAssertEqual(lines.count, 4)
    }

    func testALogThatEndsAtTheCountSaysItNamesNoTest() {
        let (f, lines) = read(passed + "\n  3 passing (3ms)\n  1 failing\n")
        XCTAssertEqual(f.failed, 1)
        XCTAssertTrue(f.unnamed)
        XCTAssertEqual(lines.last, "1 failing")
        XCTAssertTrue(lines.allSatisfy { !LogErrorLines.isPassing($0) }, "\(lines)")
    }

    func testAGreenRunnerInARedStepNamesNothing() {
        let (f, lines) = read(passed.replacingOccurrences(of: "      1) returns", with: "      \u{2714} returns") + "\n  4 passing (3ms)\n\nError: could not upload the report\n")
        XCTAssertNil(f.failed)
        XCTAssertEqual(lines.last, "Error: could not upload the report")
        XCTAssertTrue(lines.allSatisfy { !LogErrorLines.isPassing($0) }, "\(lines)")
    }

    // MARK: Jest

    private let jest = """
    PASS ./a.test.js
    FAIL ./j.test.js
      \u{25CF} Console

        console.error
          noise

          at Object.error (j.test.js:1:117)

      \u{25CF} Sample list \u{203A} finds a guest by phone

        expect(received).toBe(expected) // Object.is equality

        Expected: 1
        Received: 0

        > 1 | describe('Sample list',()=>{
            |                             ^

          at Object.toBe (j.test.js:1:142)

    FAIL ./k.test.js
      \u{25CF} Test suite failed to run

        Jest encountered an unexpected token

        Here's what you can do:
         \u{2022} If you are trying to use ECMAScript Modules, see the docs

        Details:

        SyntaxError: /src/k.test.js: Missing semicolon. (1:6)

    Test Suites: 2 failed, 1 passed, 3 total
    Tests:       1 failed, 4 passed, 5 total
    """

    func testJest() {
        let (f, lines) = read(jest)
        XCTAssertEqual(f.names, ["Sample list \u{203A} finds a guest by phone", "./k.test.js failed to run"])
        XCTAssertEqual(f.tests[0].errors, ["expect(received).toBe(expected) // Object.is equality", "Expected: 1", "Received: 0"])
        XCTAssertEqual(f.tests[1].errors, ["SyntaxError: /src/k.test.js: Missing semicolon. (1:6)"])
        XCTAssertEqual(f.failed, 2)
        XCTAssertEqual(lines.last, "SyntaxError: /src/k.test.js: Missing semicolon. (1:6)")
    }

    func testJestThroughTurboWithAnotherPackageBetweenTheLines() {
        var mixed: [String] = []
        for (i, line) in jest.components(separatedBy: "\n").enumerated() {
            mixed.append("@acme/app:test: \(line)")
            if i % 3 == 0 { mixed.append("@acme/web:test: PASS ./error\(i).test.js") }
        }
        XCTAssertEqual(LogFailures(mixed).names, ["Sample list \u{203A} finds a guest by phone", "./k.test.js failed to run"])
        XCTAssertEqual(LogFailures(mixed.map { "2026-12-23T10:00:00.123Z " + $0 }).names.count, 2, "with Bitbucket's times")
    }

    func testAGreenJestNamesNothing() {
        let f = LogFailures(["PASS ./a.test.js", "  \u{25CF} Console", "Test Suites: 1 passed, 1 total", "Tests:       4 passed, 4 total"])
        XCTAssertTrue(f.tests.isEmpty && f.failed == nil)
    }

    // MARK: Flutter

    func testFlutter() {
        let (f, lines) = read("""
        00:02 +0: shows an error when not found
        00:02 +1 -1: Sample list finds a guest [E]
          Expected: <1>
            Actual: <0>
          
          package:matcher                                     expect
          test/a_test.dart 2:106                              main.<fn>.<fn>

        To run this test again: dart test a_test.dart
        00:02 +1 -1: Sample list draws the row
        \u{2550}\u{2550}\u{2561} EXCEPTION CAUGHT BY FLUTTER TEST FRAMEWORK \u{255E}\u{2550}\u{2550}
        The following TestFailure was thrown running a test:
        Expected: exactly one matching candidate
          Actual: _TextWidgetFinder:<Found 0 widgets with text "A": []>
           Which: means none were found but one was expected

        When the exception was thrown, this was the stack:
        #4      main.<anonymous closure> (file:///a_test.dart:2:200)
        00:02 +1 -2: Sample list draws the row [E]
          Test failed. See exception logs above.
          The test description was: draws the row
        00:03 +1 -2: Some tests failed.
        """)
        XCTAssertEqual(f.count, 2)
        XCTAssertEqual(f.names, ["Sample list finds a guest", "Sample list draws the row"])
        XCTAssertEqual(f.tests[0].errors, ["Expected: <1>", "Actual: <0>"])
        XCTAssertEqual(f.tests[1].errors.first, "Expected: exactly one matching candidate")
        XCTAssertEqual(lines, ["Expected: <1>", "Actual: <0>", "Expected: exactly one matching candidate"])
    }

    // MARK: Node, tsc, Dart

    func testNodesOwnRunner() {
        let (f, lines) = read("""
        \u{2714} passes on error (0.2ms)
        \u{2716} release notes are kept (0.2ms)
        \u{2139} tests 2
        \u{2139} fail 1

        \u{2716} failing tests:

        test at n.test.mjs:2:33
        \u{2716} release notes are kept (0.236708ms)
          AssertionError [ERR_ASSERTION]: 1 == 2
              at TestContext.<anonymous> (file:///n.test.mjs:2:75)
        """)
        XCTAssertEqual(f.failed, 1)
        XCTAssertEqual(f.names, ["release notes are kept"])
        XCTAssertEqual(lines, ["AssertionError [ERR_ASSERTION]: 1 == 2"])
    }

    func testCompilerErrorsAreNoTests() {
        let (f, lines) = read("""
        > tsc --noEmit
        src/a.ts(12,5): error TS2322: Type 'string' is not assignable to type 'number'.
        @acme/web:typecheck: src/b.ts:3:1 - error TS2304: Cannot find name 'x'.
          error \u{2022} Undefined name 'y' \u{2022} lib/c.dart:4:2 \u{2022} undefined_identifier
        """)
        XCTAssertTrue(f.tests.isEmpty && !f.isTests && !f.unnamed)
        XCTAssertEqual(f.errors.count, 3)
        XCTAssertEqual(lines.first, "src/a.ts(12,5): error TS2322: Type 'string' is not assignable to type 'number'.")
    }

    func testALongNameKeepsTheTestsOwnTitle() {
        XCTAssertEqual(LogFailures.shorterNames("a \u{203A} b \u{203A} c"), ["a \u{203A} b \u{203A} c", "\u{2026} \u{203A} b \u{203A} c", "\u{2026} \u{203A} c"])
        let suite = String(repeating: "word ", count: 40).trimmingCharacters(in: .whitespaces)
        XCTAssertEqual(LogFailures(tests: [.init(suite + " \u{203A} lists the guests", [])]).names, ["\u{2026} \u{203A} lists the guests"])
    }

    func testPassingLines() {
        for line in ["  \u{2714} P0: returns 404 error", "\u{2713} fails well (3 ms)", "PASS src/error.test.ts", "  12 passing (3s)", "ok 3 not found", "00:02 +3 -1: shows an error", "@acme/app:test: PASS ./error.test.js"] {
            XCTAssertTrue(LogErrorLines.isPassing(line), line)
        }
        for line in ["  1 failing", "  1) returns the list", "00:02 +1 -1: finds a guest [E]", "00:03 +1 -2: Some tests failed.", "FAIL ./a.test.js", "not ok 2 x"] {
            XCTAssertFalse(LogErrorLines.isPassing(line), line)
        }
    }

    func testTheLastCompleteRunOfALongLogIsReadQuickly() {
        let log = (0..<4000).map { "    \u{2714} P0: returns 404 error when item \($0) is not found" } + ["  4000 passing (9s)", "  1 failing", "", "  1) one:", "     Error: no"]
        let from = Date()
        XCTAssertEqual(LogFailures(log).names, ["one"])
        XCTAssertLessThan(Date().timeIntervalSince(from), 2)
    }
}
