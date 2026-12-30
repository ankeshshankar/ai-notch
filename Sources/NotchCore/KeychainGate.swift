import Foundation
import Security

/// Who may touch the Keychain: only the signed, installed app bundle. A dev copy (`.build/`,
/// ad-hoc signed, a new cdhash per build) is not in the items' access lists, so any read from it
/// raises a password prompt; it must never get that far.
///
/// Two kinds of installed app exist. One signed by an Apple developer team names that team in its
/// Info.plist (`AINotchAppGroup`, `<team>.info.ankeshshiv.notch`) and must carry its certificate.
/// The published one is signed ad hoc, so there is no certificate to check: it must have the app's
/// identifier, an unbroken signature, and be in an Applications folder.
public enum KeychainGate {
    public static let identifier = "info.ankeshshiv.notch"
    public static let offVariable = "CLAUDE_NOTCH_NO_KEYCHAIN"

    /// The signature the installed app must have, for the team it says it is from (nil: ad hoc).
    public static func requirement(team: String?) -> String {
        guard let team else { return "identifier \"\(identifier)\"" }
        return "identifier \"\(identifier)\" and anchor apple generic and certificate leaf[subject.OU] = \"\(team)\""
    }

    /// The team in an app group's name; nil without a group, or when the name is not one of ours.
    public static func team(group: String?) -> String? {
        guard let group, group.hasSuffix("." + identifier) else { return nil }
        let team = String(group.dropLast(identifier.count + 1))
        guard team.count == 10, team.allSatisfy({ $0.isASCII && ($0.isUppercase || $0.isNumber) }) else { return nil }
        return team
    }

    /// The decision, on plain inputs (no Keychain, no signature check), so a test can drive it.
    /// `group` is the bundle's `AINotchAppGroup`.
    public static func decide(environment: [String: String], bundlePath: String, group: String?, home: String, signatureValid: Bool) -> Bool {
        if environment[offVariable] == "1" { return false }
        guard bundlePath.hasSuffix(".app") else { return false }
        if let group, !group.isEmpty {
            // It says it is from a team: that name must be readable, and its signature must hold.
            guard team(group: group) != nil else { return false }
        } else {
            let folder = (bundlePath as NSString).deletingLastPathComponent
            guard folder == "/Applications" || folder == home + "/Applications" else { return false }
        }
        return signatureValid
    }

    /// Whether the running binary matches `requirement(team:)`.
    public static func ownSignatureValid(team: String?) -> Bool {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return false }
        var req: SecRequirement?
        guard SecRequirementCreateWithString(requirement(team: team) as CFString, [], &req) == errSecSuccess, let req else { return false }
        return SecCodeCheckValidity(code, [], req) == errSecSuccess
    }

    /// The answer for this process, worked out once.
    public static let allowed: Bool = {
        let env = ProcessInfo.processInfo.environment
        if env[offVariable] == "1" { return false }
        let path = Bundle.main.bundlePath
        guard path.hasSuffix(".app") else { return false }
        let group = Bundle.main.object(forInfoDictionaryKey: "AINotchAppGroup") as? String
        return decide(environment: env, bundlePath: path, group: group, home: NSHomeDirectory(), signatureValid: ownSignatureValid(team: team(group: group)))
    }()
}
