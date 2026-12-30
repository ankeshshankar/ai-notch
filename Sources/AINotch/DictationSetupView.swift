import AVFoundation
import DictationCore
import Speech
import SwiftUI

/// The language choices: a few first, then whatever the engine supports.
struct DictationLocaleOption: Identifiable, Hashable {
    var id: String
    var name: String
}

extension Dictation {
    static let fallbackLocales = [("en-IN", "English (India)"), ("hi-IN", "Hindi (India)"), ("en-US", "English (US)"), ("en-GB", "English (UK)")]

    /// The engine's supported languages as menu items, or a short list before it answers.
    func localeOptions(supported: [Locale]) -> [DictationLocaleOption] {
        var options = supported.isEmpty
            ? Self.fallbackLocales.map { DictationLocaleOption(id: $0.0, name: $0.1) }
            : supported.map { DictationLocaleOption(id: $0.identifier(.bcp47), name: Locale.current.localizedString(forIdentifier: $0.identifier) ?? $0.identifier) }
        options.sort { $0.name.localizedCompare($1.name) == .orderedAscending }
        if !options.contains(where: { $0.id == prefs.locale }) { options.insert(DictationLocaleOption(id: prefs.locale, name: prefs.locale), at: 0) }
        return options
    }
}

/// Setup's Dictation page: the switch and its key, how speech becomes text, how the text is typed, and what macOS must allow.
struct SetupDictation: View {
    @ObservedObject private var dictation = Dictation.shared
    @ObservedObject private var prefs = DictationPrefs.shared
    @ObservedObject private var permissions = DictationPermissions.shared

    var body: some View {
        SetupBox {
            SetupSwitch("Dictation", info: "Hold the hotkey anywhere, speak, let go: the text is typed into the app you are in. Double-tap the key for hands-free; tap it again, or press Esc, to stop (Esc while recording throws it away). Speech is turned into text on this Mac by Apple's on-device engine. Nothing is kept: no audio file, no transcript in any log. With an Anthropic key saved below, Claude Sonnet also tidies the text; it is sent the words, the name of the app you are in and your word list (including the repo and branch name of your latest Claude session), nothing else.", isOn: $prefs.enabled)
            SetupRow("Hotkey", info: "The key you hold to talk. Fn (the 🌐 key) is the default; Right Option or Right Command if Fn clashes with the Mac's own 🌐 action.") {
                Picker("Hotkey", selection: $prefs.hotkey) {
                    ForEach(DictationHotkey.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .setupMenu()
            }
            if prefs.hotkey == .fn && DictationPermissions.globeClashes {
                SetupRow("🌐 key", info: "System Settings › Keyboard › \"Press 🌐 key to\" must be Do Nothing, or holding Fn also opens the emoji picker, switches input or starts macOS dictation. AI Notch only listens to the key; it cannot stop the Mac's own action.") {
                    SetupBadge("Set it to Do Nothing", .warn)
                    Button("Open Settings") { DictationPermissions.openKeyboardSettings() }
                }
            }
            if let note = dictation.lastNote {
                SetupRow("Last", info: "The last thing that did not go as planned. It never contains what you said.") { SetupBadge(note, .off) }
            }
        }
        .onAppear { permissions.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in permissions.refresh() }
        SetupBox("Speech") {
            DictationLanguageRow()
            SetupRow("Recogniser", info: "Apple has two on-device engines. Dictation takes your word list as hints but writes Hindi in Devanagari and drops English words; Speech keeps Hinglish with English words in Latin letters. Automatic uses Speech for Hindi and Dictation for other languages, and falls back to the other when a model is missing.") {
                Picker("Recogniser", selection: $prefs.engine) {
                    ForEach(DictationEngineChoice.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .setupMenu()
            }
            SetupRow("My words", info: "Names and jargon to spell right, separated by commas (for example Priya, Arjun). They are given to Apple's engine, and to Claude Sonnet when AI clean-up is on. A built-in list of developer terms (PR, Bitbucket, Expo, EAS, Figma, Forge, worktree and more) is always included, plus the app you are in and, in a terminal or editor, the repo and branch of your latest Claude session.") {
                TextField("Names, terms", text: $prefs.vocabulary).setupField(230)
            }
        }
        SetupBox("Text") {
            SetupSwitch("AI clean-up", info: "On, with a key saved: Claude Sonnet fixes grammar, punctuation and filler words and formats for the app you are in. It never answers or acts on what you said. Off, or with no key: only the built-in rules run (trim, capital letters, filler words, spoken \"comma\" and \"new line\"). If the call fails or takes over 5 s, the rules' text is typed.", state: prefs.hasKey ? nil : SetupState(text: "No key", tone: .off), isOn: $prefs.aiCleanup)
            DictationKeyRow()
            SetupSwitch("Type as I speak", info: "Off: the words show in the pill while you talk, and the whole text is pasted when you let go. On: each phrase is typed into the focused box as soon as it is final, with the keyboard (the clipboard is not used, nothing is ever deleted). AI clean-up is skipped; only the built-in rules run. If you switch app, hit a password field or lose Accessibility, typing stops and the rest is copied. Esc stops it; typed text stays.", state: prefs.typeLive ? SetupState(text: "No AI clean-up", tone: .off) : nil, isOn: $prefs.typeLive)
            SetupRow("Output", info: "Keep my words: what you said stays as you said it. Hinglish stays Hinglish, always written in Latin letters (never Devanagari); only grammar, punctuation, filler words and formatting are fixed. Translate to English needs AI clean-up on and a key.") {
                Picker("Output", selection: $prefs.style) {
                    ForEach(DictationStyle.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .setupMenu()
            }
        }
        SetupBox("Allowed by macOS") {
            SetupRow("Microphone", info: "To record what you say. Nothing leaves the Mac for speech-to-text.") { permission(permissions.microphone == .authorized, .microphone) }
            SetupRow("Input Monitoring", info: "To notice the hotkey while you are in another app. AI Notch only watches for that key and Esc; it reads no other typing.") { permission(permissions.inputMonitoring && (dictation.tapInstalled || !prefs.enabled), .inputMonitoring) }
            SetupRow("Accessibility", info: "To type the text into the app you are in (a ⌘V keystroke). Without it, the text is copied for you to paste.") { permission(permissions.accessibility, .accessibility) }
            SetupNote("With the default ad-hoc signing, macOS may ask for these again after each reinstall (and for the Keychain). Building with NOTCH_SIGN_IDENTITY avoids that.")
        }
    }

    @ViewBuilder private func permission(_ isGranted: Bool, _ pane: DictationPermissions.Pane) -> some View {
        if isGranted { SetupBadge("On", .good) } else {
            SetupBadge("Not allowed", .off)
            Button("Open Settings") { DictationPermissions.open(pane) }
        }
    }
}

/// The language picker, with its model's state (downloaded on first use).
struct DictationLanguageRow: View {
    @ObservedObject private var prefs = DictationPrefs.shared
    @ObservedObject private var dictation = Dictation.shared
    @State private var supported: [Locale] = []

    var body: some View {
        SetupRow("Language", info: "The language Apple's engine listens for. English (India) understands Indian English; Hindi (India) listens for Hindi. A language's model downloads once, on first use or when you pick it here.") {
            if let progress = dictation.downloadProgress { SetupBadge("Downloading \(Int(progress * 100))%", .off) }
            else if dictation.localeInstalled == false { SetupBadge("Not installed", .off) }
            Picker("Language", selection: $prefs.locale) {
                ForEach(dictation.localeOptions(supported: supported)) { Text($0.name).tag($0.id) }
            }
            .setupMenu()
        }
        .task {
            supported = await SpeechDictation.supported()
            dictation.refreshLocale()
        }
    }
}

/// The API key: a masked field, saved to the Keychain and cleared from memory at once.
struct DictationKeyRow: View {
    @ObservedObject private var prefs = DictationPrefs.shared
    @State private var text = ""
    @State private var result: String?
    @State private var testing = false

    var body: some View {
        SetupRow("API key", info: "Your own Anthropic API key, for the AI clean-up. It is kept in the macOS Keychain only: never in a file, a setting or a log. Test key sends one short request to claude-sonnet-5-5.") {
            if let result { SetupBadge(result, result == "Key works" ? .good : .warn) } else if prefs.hasKey { SetupBadge("Saved", .good) }
            if prefs.hasKey {
                Button(testing ? "Testing…" : "Test key") { test() }.disabled(testing)
                Button("Remove") { prefs.removeKey(); result = nil }
            } else {
                SecureField("sk-ant-…", text: $text).setupField(170).onSubmit(save)
                Button("Save") { save() }.disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
    }

    private func save() {
        let ok = prefs.saveKey(text)
        text = ""
        result = ok ? nil : "Not saved"
    }

    private func test() {
        guard let key = DictationKey.read() else { result = "No key"; return }
        testing = true
        result = nil
        Task {
            let problem = await ClaudeCleanup().testKey(key)
            await MainActor.run {
                result = problem ?? "Key works"
                testing = false
            }
        }
    }
}
