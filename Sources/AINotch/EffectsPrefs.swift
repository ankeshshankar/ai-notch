import Foundation
import NotchCore

/// Setup's switches for the notch and for staying awake. Read live.
@MainActor
final class EffectsPrefs: ObservableObject {
    static let shared = EffectsPrefs()

    /// The plan limit beside the closed notch.
    @Published var limitOnNotch: Bool { didSet { save(ClosedLimit.saved(UserDefaults.standard.stringArray(forKey: ClosedLimit.key), on: limitOnNotch), ClosedLimit.key) } }
    /// Hold the Mac awake while an agent works (KeepAwake).
    @Published var keepAwake: Bool { didSet { save(keepAwake, "effects.keepAwake") } }
    /// Keep holding on battery too (it still lets go below 20%).
    @Published var keepAwakeOnBattery: Bool { didSet { save(keepAwakeOnBattery, "effects.keepAwakeOnBattery") } }
    /// Stay awake with the lid closed while an agent works (LidAwake; needs the root helper).
    @Published var lidAwake: Bool { didSet { save(lidAwake, "effects.lidAwake"); LidAwake.shared.settingChanged() } }

    private init() {
        let defaults = UserDefaults.standard
        limitOnNotch = ClosedLimit.isOn(defaults.stringArray(forKey: ClosedLimit.key))
        keepAwake = defaults.object(forKey: "effects.keepAwake") as? Bool ?? true
        keepAwakeOnBattery = defaults.object(forKey: "effects.keepAwakeOnBattery") as? Bool ?? true
        // `--preview --lid-on` shows the switch on, whatever is saved.
        lidAwake = (CommandLine.arguments.contains("--preview") || CommandLine.arguments.contains("--setup-preview")) && CommandLine.arguments.contains("--lid-on")
            || defaults.object(forKey: "effects.lidAwake") as? Bool ?? false
    }

    private func save(_ value: Any, _ key: String) { UserDefaults.standard.set(value, forKey: key) }
}
