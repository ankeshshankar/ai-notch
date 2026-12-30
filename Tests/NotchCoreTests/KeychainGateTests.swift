import XCTest
@testable import NotchCore

/// The decision only; nothing here touches the real Keychain.
final class KeychainGateTests: XCTestCase {
    private let group = "AB12CD34EF.info.ankeshshiv.notch"

    private func decide(_ path: String, group: String?, valid: Bool = true, off: String? = nil) -> Bool {
        KeychainGate.decide(environment: off.map { [KeychainGate.offVariable: $0] } ?? [:], bundlePath: path, group: group, home: "/Users/x", signatureValid: valid)
    }

    func testTeamSignedBundleIsAllowed() {
        XCTAssertTrue(decide("/Applications/AINotch.app", group: group))
        XCTAssertTrue(decide("/Users/x/Applications/AINotch.app", group: group))
    }

    func testPublishedAdHocBundleIsAllowedOnlyWhereItIsInstalled() {
        for group in [nil, ""] as [String?] {
            XCTAssertTrue(decide("/Applications/AINotch.app", group: group))
            XCTAssertTrue(decide("/Users/x/Applications/AINotch.app", group: group))
            XCTAssertFalse(decide("/Users/x/Code/notch/.build/AINotch.app", group: group))
            XCTAssertFalse(decide("/Users/y/Applications/AINotch.app", group: group))
            XCTAssertFalse(decide("/Volumes/AI Notch/AINotch.app", group: group))
            XCTAssertFalse(decide("/Applications/Other/AINotch.app", group: group))
        }
    }

    func testEnvironmentOverrideForcesOff() {
        XCTAssertFalse(decide("/Applications/AINotch.app", group: group, off: "1"))
        XCTAssertFalse(decide("/Applications/AINotch.app", group: nil, off: "1"))
        XCTAssertTrue(decide("/Applications/AINotch.app", group: group, off: "0"))
    }

    func testBareBinaryIsRefused() {
        XCTAssertFalse(decide("/Users/x/Code/notch/.build/release", group: nil))
        XCTAssertFalse(decide("/Users/x/Code/notch/.build/release", group: group))
    }

    func testBadSignatureIsRefused() {
        XCTAssertFalse(decide("/Applications/AINotch.app", group: group, valid: false))
        XCTAssertFalse(decide("/Applications/AINotch.app", group: nil, valid: false))
    }

    func testAGroupThatNamesNoTeamIsRefused() {
        XCTAssertFalse(decide("/Applications/AINotch.app", group: "x\" or true.info.ankeshshiv.notch"))
        XCTAssertFalse(decide("/Applications/AINotch.app", group: "AB12CD34EF.com.example.other"))
        XCTAssertEqual(KeychainGate.team(group: group), "AB12CD34EF")
        XCTAssertNil(KeychainGate.team(group: "short.info.ankeshshiv.notch"))
        XCTAssertNil(KeychainGate.team(group: nil))
    }

    func testTestRunnerIsNotAllowed() {
        XCTAssertFalse(KeychainGate.allowed)
    }

    func testRequirementsParse() {
        for team in [nil, "AB12CD34EF"] as [String?] {
            var req: SecRequirement?
            XCTAssertEqual(SecRequirementCreateWithString(KeychainGate.requirement(team: team) as CFString, [], &req), errSecSuccess)
        }
    }
}
