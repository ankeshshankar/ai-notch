import SwiftUI

/// A paste field for one of the board's read-only keys. The key goes to the Keychain through
/// `security -i` on stdin (never in a process list) and is never shown again.
struct BoardKeyField: View {
    var service: String
    var label: String
    /// One service can hold more than one item (PostHog: the pasted key and the sign-in).
    var account: String? = nil
    @State private var text = ""
    @State private var saved = false
    @State private var failed = false

    var body: some View {
        HStack(spacing: 6) {
            if saved {
                Text("Key saved").font(.system(size: 11)).foregroundStyle(Palette.doneHue)
                Button("Remove") { ReleaseBoardStore.deleteKey(service: service, account: account); saved = false }.controlSize(.small)
            } else {
                SecureField("Paste \(label) key", text: $text).textFieldStyle(.roundedBorder).frame(width: 190).controlSize(.small)
                Button("Save") {
                    if ReleaseBoardStore.saveKey(service: service, secret: text, account: account ?? "api-key") { saved = true; failed = false; text = "" } else { failed = true }
                }.controlSize(.small).disabled(text.isEmpty)
                if failed { Text("Not saved").font(.system(size: 10)).foregroundStyle(Palette.failedHue) }
            }
        }
        .onAppear { saved = ReleaseBoardStore.hasKey(service: service, account: account) }
    }
}

/// The two Setup rows' switch for the four-finger tap.
struct BoardTapToggle: View {
    @State private var on = Multitouch.isEnabled
    var body: some View {
        Toggle("Four-finger tap", isOn: Binding(get: { on }, set: { on = $0; UserDefaults.standard.set($0, forKey: Multitouch.enabledKey); if $0 { Multitouch.shared.start { MainActor.assumeIsolated { ReleaseBoardController.shared.toggle() } } } else { Multitouch.shared.shutdown() } }))
            .toggleStyle(.switch).controlSize(.small).labelsHidden()
    }
}

/// Setup's PostHog row: the sign-in, its state, and (below) the pasted key as the fallback.
struct PostHogSignInRow: View {
    @ObservedObject private var auth = PostHogAuthModel.shared

    var body: some View {
        VStack(alignment: .trailing, spacing: 5) {
            switch auth.status {
            case .signedIn:
                HStack(spacing: 6) {
                    Text("Signed in").font(.system(size: 11)).foregroundStyle(Palette.doneHue)
                    Button("Sign out") { auth.signOut() }.controlSize(.small)
                }
            case .working(let text):
                HStack(spacing: 6) {
                    Text(text).font(.system(size: 11)).foregroundStyle(.secondary)
                    Button("Cancel") { auth.cancel() }.controlSize(.small)
                }
            case .waiting:
                HStack(spacing: 6) {
                    Text("Waiting for the browser").font(.system(size: 11)).foregroundStyle(.secondary)
                    Button("Open again") { auth.reopen() }.controlSize(.small)
                    Button("Cancel") { auth.cancel() }.controlSize(.small)
                }
            case .signInAgain(let why):
                HStack(spacing: 6) {
                    Text("Sign-in ended").font(.system(size: 11)).foregroundStyle(Palette.failedHue).help(why)
                    Button("Sign in with PostHog") { auth.signIn() }.controlSize(.small)
                }
            case .signedOut:
                Button("Sign in with PostHog") { auth.signIn() }.controlSize(.small)
            }
            if let note = auth.note { Text(note).font(.system(size: 10)).foregroundStyle(.secondary).multilineTextAlignment(.trailing).lineLimit(3).frame(maxWidth: 260, alignment: .trailing) }
        }
        .onAppear { auth.reload() }
    }
}

/// Setup's Linear row: the sign-in, its state, and (below) the pasted key as the fallback.
struct LinearSignInRow: View {
    @ObservedObject private var auth = LinearAuthModel.shared

    var body: some View {
        VStack(alignment: .trailing, spacing: 5) {
            switch auth.status {
            case .signedIn:
                HStack(spacing: 6) {
                    Text("Signed in").font(.system(size: 11)).foregroundStyle(Palette.doneHue)
                    Button("Sign out") { auth.signOut() }.controlSize(.small)
                }
            case .working(let text):
                HStack(spacing: 6) {
                    Text(text).font(.system(size: 11)).foregroundStyle(.secondary)
                    Button("Cancel") { auth.cancel() }.controlSize(.small)
                }
            case .waiting:
                HStack(spacing: 6) {
                    Text("Waiting for the browser").font(.system(size: 11)).foregroundStyle(.secondary)
                    Button("Open again") { auth.reopen() }.controlSize(.small)
                    Button("Cancel") { auth.cancel() }.controlSize(.small)
                }
            case .signInAgain(let why):
                HStack(spacing: 6) {
                    Text("Sign-in ended").font(.system(size: 11)).foregroundStyle(Palette.failedHue).help(why)
                    Button("Sign in with Linear") { auth.signIn() }.controlSize(.small)
                }
            case .signedOut:
                Button("Sign in with Linear") { auth.signIn() }.controlSize(.small)
            }
            if let note = auth.note { Text(note).font(.system(size: 10)).foregroundStyle(.secondary).multilineTextAlignment(.trailing).lineLimit(3).frame(maxWidth: 260, alignment: .trailing) }
        }
        .onAppear { auth.reload() }
    }
}
