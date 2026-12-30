import Combine
import Foundation

/// The one-time offer to sign in to Linear again, for reading only. One state for every page that shows it, so an
/// answer on one is an answer on all. It never signs in by itself: only `reconnect()` does, from a click.
@MainActor
final class LinearOffer: ObservableObject {
    static let key = "linear.reconnectOffer.v1"
    static let shared = LinearAuthModel.previewOffer ? sample() : LinearOffer(auth: .shared, defaults: .standard, signIn: { LinearAuthModel.shared.signIn() })

    @Published private(set) var answered: Bool
    private let auth: LinearAuthModel
    /// Nil in a picture or a preview: the answer is kept in memory only.
    private let defaults: UserDefaults?
    private let signIn: () -> Void
    private var watch: Set<AnyCancellable> = []

    init(auth: LinearAuthModel, defaults: UserDefaults?, signIn: @escaping () -> Void) {
        self.auth = auth; self.defaults = defaults; self.signIn = signIn
        answered = defaults?.bool(forKey: Self.key) ?? false
        auth.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }.store(in: &watch)
        // A sign-in made in Setup or on the Issues page answers it too.
        NotificationCenter.default.publisher(for: .linearSignedIn).sink { [weak self] _ in self?.answer() }.store(in: &watch)
    }

    /// An open offer that keeps nothing and opens nothing.
    static func sample() -> LinearOffer {
        let auth = LinearAuthModel()
        auth.take(.signedIn(scopes: ["read"]), note: nil)
        return LinearOffer(auth: auth, defaults: nil, signIn: {})
    }

    func shows(connectedBefore: Bool) -> Bool {
        guard !answered else { return false }
        switch auth.status {
        case .signedIn, .signInAgain: return true
        case .signedOut: return connectedBefore
        case .working, .waiting: return false
        }
    }

    /// Reads whether there is a sign-in, while the offer is still open.
    func check() { if defaults != nil, !answered { auth.reload() } }

    func notNow() { answer() }

    /// Answered first, so a second click cannot open the browser twice. A sign-in that fails is said on the Issues page.
    func reconnect() {
        guard !answered else { return }
        answer()
        signIn()
    }

    private func answer() {
        guard !answered else { return }
        answered = true
        defaults?.set(true, forKey: Self.key)
    }
}
