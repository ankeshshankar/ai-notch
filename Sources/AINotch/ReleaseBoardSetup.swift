import SwiftUI

/// A paste field for one of the board's read-only keys. The key goes to the Keychain through
/// `security -i` on stdin (never in a process list) and is never shown again.
struct BoardKeyField: View {
    var service: String
    var label: String
    /// One service can hold more than one item (PostHog: the pasted key and the sign-in).
    var account: String? = nil
    /// Known from elsewhere to be there.
    var isThere = false
    /// Off where a badge beside it already says how the key does.
    var saysSaved = true
    var changed: () -> Void = {}
    @State private var text = ""
    @State private var saved = false
    @State private var failed = false

    var body: some View {
        HStack(spacing: 6) {
            if saved || isThere {
                if saysSaved { Text("Key saved").font(.dk(.rowSub)).foregroundStyle(DK.green) }
                Button("Remove") { ReleaseBoardStore.deleteKey(service: service, account: account); saved = false; changed() }
            } else {
                SecureField("Paste \(label) key", text: $text).setupField(190)
                Button("Save") {
                    if ReleaseBoardStore.saveKey(service: service, secret: text, account: account ?? "api-key") { saved = true; failed = false; text = ""; changed() } else { failed = true }
                }.disabled(text.isEmpty)
                if failed { Text("Not saved").font(.dk(.rowSub)).foregroundStyle(DK.red) }
            }
        }
        .onAppear { saved = ReleaseBoardStore.hasKey(service: service, account: account) }
    }
}

/// Setup's switch for the four-finger tap.
struct BoardTapToggle: View {
    @State private var on = Multitouch.isEnabled
    var body: some View {
        Toggle("Four-finger tap", isOn: Binding(get: { on }, set: { on = $0; UserDefaults.standard.set($0, forKey: Multitouch.enabledKey); if $0 { Multitouch.shared.start { MainActor.assumeIsolated { ReleaseBoardController.shared.toggle() } } } else { Multitouch.shared.shutdown() } }))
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
                    Text("Signed in").font(.dk(.rowSub)).foregroundStyle(DK.green)
                    Button("Sign out") { auth.signOut() }
                }
            case .working(let text):
                HStack(spacing: 6) {
                    Text(text).font(.dk(.rowSub)).foregroundStyle(DK.ink3)
                    Button("Cancel") { auth.cancel() }
                }
            case .waiting:
                HStack(spacing: 6) {
                    Text("Waiting for the browser").font(.dk(.rowSub)).foregroundStyle(DK.ink3)
                    Button("Open again") { auth.reopen() }
                    Button("Cancel") { auth.cancel() }
                }
            case .signInAgain(let why):
                HStack(spacing: 6) {
                    Text("Sign-in ended").font(.dk(.rowSub)).foregroundStyle(DK.red).help(why)
                    Button("Sign in with PostHog") { auth.signIn() }
                }
            case .signedOut:
                Button("Sign in with PostHog") { auth.signIn() }
            }
            if let note = auth.note { Text(note).font(.dk(.rowSub)).foregroundStyle(DK.ink3).multilineTextAlignment(.trailing).lineLimit(3).frame(maxWidth: 260, alignment: .trailing) }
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
                    Text("Signed in").font(.dk(.rowSub)).foregroundStyle(DK.green)
                    Button("Sign out") { auth.signOut() }
                }
            case .working(let text):
                HStack(spacing: 6) {
                    Text(text).font(.dk(.rowSub)).foregroundStyle(DK.ink3)
                    Button("Cancel") { auth.cancel() }
                }
            case .waiting:
                HStack(spacing: 6) {
                    Text("Waiting for the browser").font(.dk(.rowSub)).foregroundStyle(DK.ink3)
                    Button("Open again") { auth.reopen() }
                    Button("Cancel") { auth.cancel() }
                }
            case .signInAgain(let why):
                HStack(spacing: 6) {
                    Text("Sign-in ended").font(.dk(.rowSub)).foregroundStyle(DK.red).help(why)
                    Button("Sign in with Linear") { auth.signIn() }
                }
            case .signedOut:
                Button("Sign in with Linear") { auth.signIn() }
            }
            if let note = auth.note { Text(note).font(.dk(.rowSub)).foregroundStyle(DK.ink3).multilineTextAlignment(.trailing).lineLimit(3).frame(maxWidth: 260, alignment: .trailing) }
        }
        .onAppear { auth.reload() }
    }
}
