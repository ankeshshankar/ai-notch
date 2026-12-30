import XCTest
@testable import DashCore

final class NPXToolTests: XCTestCase {
    private let eas = NPXTool(package: "eas-cli", version: "27.11.0", command: "eas")
    private var npm = URL(fileURLWithPath: "/")

    override func setUpWithError() throws {
        npm = FileManager.default.temporaryDirectory.appendingPathComponent("npx-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: npm, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: npm) }

    private func install(_ version: String, mode: Int = 0o755) throws -> String {
        let modules = npm.appendingPathComponent("_npx/\(eas.folderName)/node_modules")
        for folder in [".bin", "eas-cli"] { try FileManager.default.createDirectory(at: modules.appendingPathComponent(folder), withIntermediateDirectories: true) }
        try Data("{\"version\":\"\(version)\"}".utf8).write(to: modules.appendingPathComponent("eas-cli/package.json"))
        let tool = modules.appendingPathComponent(".bin/eas").path
        FileManager.default.createFile(atPath: tool, contents: Data("#!/bin/sh\n".utf8), attributes: [.posixPermissions: mode])
        return tool
    }

    /// The name npm 10 and 11 gave this very version's folder on the owner's Mac.
    func testTheFolderIsTheOneNpxMade() {
        XCTAssertEqual(eas.spec, "eas-cli@27.11.0")
        XCTAssertEqual(eas.folderName, "d8adebe72cddf977")
    }

    func testFoundOnlyWhenItCanRunAndIsTheRightVersion() throws {
        XCTAssertNil(eas.installed(npmFolder: npm), "nothing installed: npx installs it")
        let tool = try install("27.11.0")
        XCTAssertEqual(eas.installed(npmFolder: npm), tool)
        _ = try install("27.10.0")
        XCTAssertNil(eas.installed(npmFolder: npm), "another version")
    }

    func testAToolThatCannotRunIsNotUsed() throws {
        _ = try install("27.11.0", mode: 0o644)
        XCTAssertNil(eas.installed(npmFolder: npm))
    }

    func testAHalfInstalledToolIsToldFromAFailedRead() {
        XCTAssertTrue(NPXTool.isBroken(errors: "Error: Cannot find module '@oclif/core'\n  code: 'MODULE_NOT_FOUND'"))
        XCTAssertTrue(NPXTool.isBroken(errors: "Error [ERR_MODULE_NOT_FOUND]: Cannot find package 'x'"))
        XCTAssertFalse(NPXTool.isBroken(errors: "Error: observe:errors command failed: Not signed in"))
    }
}
