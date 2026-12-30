import XCTest
@testable import NotchCore

/// Titles of requests, on made-up prompts.
final class DayWordsTests: XCTestCase {
    private func check(_ cases: [(String, String?)], file: StaticString = #filePath, line: UInt = #line) {
        for (prompt, title) in cases { XCTAssertEqual(DayWords.title(prompt: prompt), title, prompt, file: file, line: line) }
    }

    func testContractionsAreLeftOut() {
        check([("we'll ship the invoice export", "Ship invoice export"), ("We\u{2019}ll ship the invoice export", "Ship invoice export"),
               ("I'd like the price list sorted", "Price list sorted"), ("the upload shouldn\u{2019}t drop empty rows", "Upload drop empty rows"),
               ("dont round the order total", "Round order total"), ("that's the wrong currency symbol", "Wrong currency symbol")])
        // A name keeps its own.
        XCTAssertEqual(DayWords.title(prompt: "customer's address label"), "Customer's address label")
        XCTAssertNil(DayWords.title(prompt: "I'll, you're, we've"))
    }

    func testASecondOrderEndsTheTitle() {
        check([("search box use the new icons", "Search box"), ("Rename the price column once the export passes", "Price column"),
               ("make the invoice table sortable", "Invoice table sortable")])
    }

    func testWordsThatSayNothingAreLeftOut() {
        check([("export already works today properly", "Export works"), ("invoice export fro admins", "Invoice export"), ("report fro admins", "Report for admins"),
               ("jsut resize the logo image", "Resize logo image"), ("plan b for the import job", "Plan for import job"), ("option b for the import job", "Option b")])
        XCTAssertNil(DayWords.title(prompt: "ok do something already"))
    }

    func testNamesKeepTheirSpelling() {
        check([("merge the pr", "Merge PR"), ("review pr 214 for the ios build", "PR 214"), ("API errors in posthog", "API errors"),
               ("update the figma file", "Figma file"), ("open prs on github", "PRs on GitHub"), ("android ui tests", "Android UI tests")])
    }

    func testASecretNeverComesThrough() {
        for prompt in ["we'll use token hunter2 for the search page", "password\u{2019}s hunter2 login", "don't put the key hunter2 in the config"] {
            XCTAssertFalse(DayWords.title(prompt: prompt)?.contains("hunter2") ?? false, prompt)
        }
    }
}
