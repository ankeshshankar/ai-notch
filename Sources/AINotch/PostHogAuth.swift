import AppKit
import BoardCore
import Foundation
import DashCore
import Security

// Sign in with PostHog: the same round trip as Sign in with Datadog (DatadogAuth.swift). Dynamic
// Client Registration of a public client, the code with PKCE S256, a single-use listener on
// 127.0.0.1, and the code exchanged for an access token and a refresh token. The pure parts (PKCE,
// the requests, the parsing, which credential wins) are BoardCore's PostHogOAuth, unit-tested.
//
// Tokens and the registered client live in one Keychain item: service `ai-notch.posthog`, account
// `oauth`. The pasted personal key is the same service, account `api-key`, and stays as the
// fallback. No token, code, verifier or secret ever reaches a log.

/// Tests only: a stand-in for PostHog's sign-in on this Mac (scripts/dev/test-renewal-race.py).
enum PostHogEndpoint {
    private static var env: [String: String] { ProcessInfo.processInfo.environment }
    static let stub: String? = StubAddress.read("CLAUDE_NOTCH_POSTHOG_STUB")
    /// With a stub, the sign-in is a file in this folder; the Keychain is never used.
    static var testDir: URL? { stub == nil ? nil : env["CLAUDE_NOTCH_POSTHOG_DIR"]?.nonEmpty.map { URL(fileURLWithPath: $0) } }
    /// With a stub, the sign-in page's address is appended to this file; no browser opens.
    static var testBrowser: String? { stub == nil ? nil : env["CLAUDE_NOTCH_POSTHOG_TEST_BROWSER"]?.nonEmpty }
}

enum PostHogStore {
    static let service = "ai-notch.posthog"
    static let account = "oauth"
    static let keyAccount = "api-key"

    private static var testFile: URL? { PostHogEndpoint.testDir?.appendingPathComponent("token.json") }

    static func load() -> PostHogOAuth.Token? {
        if PostHogEndpoint.stub != nil { return testFile.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode(PostHogOAuth.Token.self, from: $0) } }
        return KeychainBlob.read(service: service, account: account).flatMap { try? JSONDecoder().decode(PostHogOAuth.Token.self, from: $0) }
    }

    @discardableResult
    static func save(_ token: PostHogOAuth.Token) -> Bool {
        guard let data = try? JSONEncoder().encode(token) else { return false }
        if PostHogEndpoint.stub != nil { return testFile.map { (try? data.write(to: $0, options: .atomic)) != nil } ?? false }
        let status = KeychainBlob.write(data, service: service, account: account, label: "AI Notch: PostHog sign-in")
        if status != errSecSuccess { noteBuildLog("posthog: could not save the sign-in to the Keychain (OSStatus \(status))") }
        return status == errSecSuccess
    }

    static func delete() {
        if PostHogEndpoint.stub != nil { testFile.map { try? FileManager.default.removeItem(at: $0) }; return }
        KeychainBlob.delete(service: service, account: account)
    }

    /// The pasted key: account `api-key`, else an item of the service that is not the sign-in.
    /// The any-account lookup runs only when there is no sign-in item: it goes through
    /// /usr/bin/security, which the app-made sign-in item does not trust, so it would prompt.
    nonisolated static func personalKey() -> String? {
        if PostHogEndpoint.stub != nil { return nil }
        if let found = KeychainItem.read(service: service, account: keyAccount) { return found.secret }
        guard KeychainBlob.read(service: service, account: account) == nil else { return nil }
        if let found = KeychainItem.read(service: service), found.account != account { return found.secret }
        return nil
    }
}

/// The sign-in's state, for Setup.
enum PostHogSignIn: Equatable, Sendable {
    case signedOut
    case working(String)
    case waiting
    case signedIn(scopes: [String])
    case signInAgain(String)
}

/// What a PostHog request came back with.
struct PostHogReply: Sendable {
    var data: Data?
    var status: Int = 0
    /// A short reason when there is no data.
    var problem: String?
    /// No sign-in and no key.
    var needsSignIn = false
    /// Seconds the server asked to wait (Retry-After on a 429), capped at an hour.
    var retryAfter: Double?
}

actor PostHogAuth {
    static let shared = PostHogAuth()

    private let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.timeoutIntervalForRequest = 20
        config.httpAdditionalHeaders = ["User-Agent": "AI-Notch"]
        return URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
    }()

    private var token: PostHogOAuth.Token?
    private var loaded = false
    private var note: String?
    private var signInTask: Task<Void, Never>?
    private var callback: LoopbackCallback?
    private var authorizeURL: URL?
    private var refreshTask: Task<String?, Never>?
    private var issuedAt: Double = 0
    private var refreshFailedAt: Double = -.infinity

    private var now: Double { Date().timeIntervalSince1970 }

    // MARK: State

    private func ensureLoaded() {
        guard !loaded else { return }
        loaded = true
        token = PostHogStore.load()
        publish()
    }

    func reload() { loaded = false; ensureLoaded(); publish() }

    private func derived() -> PostHogSignIn {
        guard let token else { return .signedOut }
        if let ended = token.ended { return .signInAgain(ended) }
        return .signedIn(scopes: token.scopes)
    }

    private func publish(_ next: PostHogSignIn? = nil) {
        let status = next ?? derived(), note = self.note
        DispatchQueue.main.async { MainActor.assumeIsolated { PostHogAuthModel.shared.take(status, note: note) } }
    }

    // MARK: Requests with the right credential

    /// Sends `request` with the sign-in's access token (renewed first when it ends soon; once more
    /// after a 401), else the pasted key. The request carries no Authorization yet.
    func send(_ request: URLRequest, host: String) async -> PostHogReply {
        ensureLoaded()
        var request = request
        let usable = token.flatMap { $0.host == host ? $0 : nil }
        switch PostHogOAuth.source(token: usable, key: PostHogStore.personalKey()) {
        case .none:
            if let ended = usable?.ended { return PostHogReply(problem: ended, needsSignIn: true) }
            return PostHogReply(needsSignIn: true)
        case .personalKey:
            guard let key = PostHogStore.personalKey() else { return PostHogReply(needsSignIn: true) }
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            return await Self.perform(request, rejected: "key rejected")
        case .oauth:
            guard var access = await accessToken() else {
                if let ended = token?.ended { return PostHogReply(problem: ended, needsSignIn: true) }
                return PostHogReply(problem: "sign-in not renewed")
            }
            for attempt in 0..<2 {
                request.setValue("Bearer \(access)", forHTTPHeaderField: "Authorization")
                let reply = await Self.perform(request, rejected: "sign-in rejected")
                guard reply.status == 401, attempt == 0 else { return reply }
                guard let next = await unauthorized(access: access) else { return reply }
                access = next
            }
            return PostHogReply(problem: "sign-in rejected")
        }
    }

    private static func perform(_ request: URLRequest, rejected: String) async -> PostHogReply {
        guard let (data, response) = try? await BuildHTTP.session.data(for: request), let http = response as? HTTPURLResponse else {
            return PostHogReply(problem: "no answer")
        }
        if http.statusCode == 401 || http.statusCode == 403 { return PostHogReply(status: http.statusCode, problem: rejected) }
        guard http.statusCode == 200 else {
            let wait = http.statusCode == 429 ? (RetryAfter.seconds(http.value(forHTTPHeaderField: "Retry-After")) ?? 60) : nil
            return PostHogReply(status: http.statusCode, problem: http.statusCode == 429 ? "rate limited" : "HTTP \(http.statusCode)", retryAfter: wait)
        }
        return PostHogReply(data: data, status: 200)
    }

    /// The current access token, renewed first when it ends within five minutes.
    private func accessToken() async -> String? {
        guard let token, token.ended == nil else { return nil }
        if !token.needsRefresh(now: now) { return token.access }
        return await renew(from: token.access)
    }

    /// A request with `access` got a 401: renewed once, unless that token is brand new.
    private func unauthorized(access: String) async -> String? {
        guard let token, token.ended == nil else { return nil }
        if token.access != access { return token.access }
        if now - issuedAt < 30 {
            end("PostHog refused the sign-in (401) right after it was issued. Sign in again.")
            return nil
        }
        return await renew(from: access, force: true)
    }

    private func renew(from access: String, force: Bool = false) async -> String? {
        if let token, token.ended == nil, token.access != access, !token.needsRefresh(now: now) { return token.access }
        if let refreshTask { return await refreshTask.value }
        if now - refreshFailedAt < 60 {
            if let token, !force, now < token.expiry { return token.access }
            return nil
        }
        let task = Task { await self.runRenewal() }
        refreshTask = task
        let result = await task.value
        refreshTask = nil
        return result
    }

    private func runRenewal() async -> String? {
        guard let current = token, current.ended == nil else { return nil }
        guard !current.refresh.isEmpty else {
            end("PostHog gave no refresh token, so the sign-in lasted an hour.")
            return nil
        }
        guard let url = PostHogOAuth.tokenURL(current.host) else { return nil }
        let answer = await tokenRequest(url, PostHogOAuth.refreshForm(clientId: current.clientId, refresh: current.refresh))
        // A new sign-in (or a sign-out) while this renewal was on its way wins: the old one's answer is dropped.
        guard self.token?.signedInAt == current.signedInAt else {
            return self.token.flatMap { $0.host == current.host && $0.ended == nil ? $0.access : nil }
        }
        switch answer {
        case .success(let issued):
            let next = PostHogOAuth.renewed(current, with: issued, now: now)
            token = next
            issuedAt = now
            PostHogStore.save(next)
            noteBuildLog("posthog: sign-in renewed (\(Int(issued.expiresIn / 60)) min)")
            publish()
            return next.access
        case .failure(.transient(let why)):
            refreshFailedAt = now
            noteBuildLog("posthog: renewing the sign-in failed for now: \(why)")
            return now < current.expiry ? current.access : nil
        case .failure(.invalidClient):
            end("AI Notch's registration in PostHog is gone. Sign in again; it registers anew.")
            return nil
        case .failure(.invalidGrant):
            end("Your PostHog sign-in ended (expired or revoked).")
            return nil
        case .failure(.refused(let why)):
            end("PostHog refused to renew the sign-in: \(why)")
            return nil
        }
    }

    /// The refresh token is refused: the tokens are wiped, the reason kept.
    private func end(_ why: String) {
        guard var current = token else { return }
        current.access = ""
        current.refresh = ""
        current.ended = why
        token = current
        PostHogStore.save(current)
        noteBuildLog("posthog: sign-in ended: \(why)")
        publish()
    }

    // MARK: Sign in, sign out

    func signIn(host: String) {
        guard signInTask == nil else { reopen(); return }
        note = nil
        signInTask = Task { await self.runSignIn(host: host) }
    }

    func cancelSignIn() { signInTask?.cancel(); callback?.cancel() }

    func reopen() {
        guard let authorizeURL, signInTask != nil else { return }
        Task { await Self.open(authorizeURL) }
    }

    func signOut() {
        cancelSignIn()
        PostHogStore.delete()
        token = nil
        note = "Signed out on this Mac. To revoke it in PostHog too: Settings → User → Authorized apps."
        noteBuildLog("posthog: signed out")
        publish()
    }

    private func runSignIn(host: String) async {
        defer { signInTask = nil; callback = nil; authorizeURL = nil; publish() }
        ensureLoaded()
        var retried = false
        // A registration lives in the stored blob: reused while it names the redirect and host.
        var registered: PostHogOAuth.Client? = token.flatMap { $0.host == host && !$0.clientId.isEmpty ? PostHogOAuth.Client(clientId: $0.clientId, redirectUris: $0.redirectUris) : nil }
        while !Task.isCancelled {
            publish(.working("Opening PostHog…"))
            let state = PostHogOAuth.random(24)
            let verifier = PostHogOAuth.random(96)
            guard let listener = LoopbackCallback.bind(ports: PostHogOAuth.ports, state: state, brand: "PostHog")
                ?? LoopbackCallback.bind(ports: [0], state: state, brand: "PostHog") else {
                note = "No free port on 127.0.0.1 for PostHog's answer."
                return
            }
            callback = listener
            let redirect = PostHogOAuth.redirect(listener.port)
            var client = registered.flatMap { $0.redirectUris.contains(redirect) ? $0 : nil }
            if client == nil {
                let redirects = PostHogOAuth.ports.contains(listener.port) ? PostHogOAuth.ports.map(PostHogOAuth.redirect) : [redirect]
                switch await register(host: host, redirects: redirects) {
                case .success(let new):
                    client = new
                    registered = new
                    noteBuildLog("posthog: registered AI Notch (\(new.redirectUris.count) loopback redirect\(new.redirectUris.count == 1 ? "" : "s"))")
                case .failure(let failure):
                    listener.cancel()
                    if Task.isCancelled { return }
                    note = failure.message
                    noteBuildLog("posthog: registration failed: \(failure.message)")
                    return
                }
            }
            guard let client, let url = PostHogOAuth.authorizeURL(host: host, clientId: client.clientId, redirect: redirect, state: state,
                                                                  challenge: PostHogOAuth.challenge(verifier)) else { listener.cancel(); return }
            authorizeURL = url
            noteBuildLog("posthog: sign-in waiting for the browser on 127.0.0.1:\(listener.port)")
            await Self.open(url)
            publish(.waiting)
            let outcome = await listener.wait(timeout: 300)
            listener.cancel()
            callback = nil
            authorizeURL = nil
            switch outcome {
            case .cancelled:
                noteBuildLog("posthog: sign-in cancelled")
                return
            case .timedOut:
                note = "No answer from the browser in 5 minutes. Sign in to try again."
                noteBuildLog("posthog: sign-in timed out")
                return
            case .answer(let answer):
                if let error = answer.error {
                    if ["invalid_client", "unauthorized_client"].contains(error), !retried {
                        retried = true
                        registered = nil
                        noteBuildLog("posthog: PostHog no longer knows the client (\(error)); registering again")
                        continue
                    }
                    note = error == "access_denied" ? "Access was not allowed in PostHog." : "PostHog said \(error)\(answer.errorDescription.map { ": \($0)" } ?? "")."
                    noteBuildLog("posthog: sign-in refused in the browser: \(error)")
                    return
                }
                guard let code = answer.code, let tokenURL = PostHogOAuth.tokenURL(host) else { return }
                publish(.working("Finishing…"))
                switch await tokenRequest(tokenURL, PostHogOAuth.codeForm(clientId: client.clientId, code: code, redirect: redirect, verifier: verifier)) {
                case .success(let issued):
                    let signedIn = PostHogOAuth.Token(access: issued.access, refresh: issued.refresh ?? "", expiry: now + issued.expiresIn,
                                                      scopes: issued.scopes ?? PostHogOAuth.scopes, clientId: client.clientId, host: host,
                                                      redirectUris: client.redirectUris, signedInAt: now)
                    token = signedIn
                    issuedAt = now
                    refreshFailedAt = -.infinity
                    note = PostHogStore.save(signedIn) ? nil : "Signed in, but the Keychain did not keep it; it lasts until AI Notch quits."
                    noteBuildLog("posthog: signed in (scopes \(signedIn.scopes.joined(separator: " "))\(issued.refresh == nil ? ", no refresh token" : ""))")
                    DispatchQueue.main.async { NotificationCenter.default.post(name: .posthogSignedIn, object: nil) }
                    return
                case .failure(.invalidClient) where !retried:
                    retried = true
                    registered = nil
                    noteBuildLog("posthog: the token endpoint does not know the client; registering again")
                    continue
                case .failure(let failure):
                    if Task.isCancelled { return }
                    note = "Signing in failed: \(failure.message)"
                    noteBuildLog("posthog: code exchange failed: \(failure.message)")
                    return
                }
            }
        }
    }

    private static func open(_ url: URL) async {
        if PostHogEndpoint.stub != nil { return StubAddress.browse(url, file: PostHogEndpoint.testBrowser) }
        await MainActor.run { _ = SafeLink.open(url, for: .posthog) }
    }

    // MARK: Network

    private func register(host: String, redirects: [String]) async -> Result<PostHogOAuth.Client, PostHogOAuth.Failure> {
        guard let url = PostHogOAuth.registerURL(host), let body = PostHogOAuth.registrationBody(redirects: redirects) else { return .failure(.refused("no registration URL")) }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = body
        guard let (data, response) = try? await session.data(for: request), let http = response as? HTTPURLResponse else {
            return .failure(.transient("PostHog did not answer the registration."))
        }
        return PostHogOAuth.parseRegistration(status: http.statusCode, data: data, redirects: redirects)
    }

    private func tokenRequest(_ url: URL, _ form: [(String, String)]) async -> Result<PostHogOAuth.Issued, PostHogOAuth.Failure> {
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = PostHogOAuth.formBody(form)
        guard let (data, response) = try? await session.data(for: request), let http = response as? HTTPURLResponse else {
            return .failure(.transient("PostHog did not answer."))
        }
        return PostHogOAuth.parseToken(status: http.statusCode, data: data)
    }

    /// `--posthog-auth status`: the state in words, never a token.
    func describe() -> String {
        ensureLoaded()
        switch derived() {
        case .signedOut: return "signed out" + (PostHogStore.personalKey() != nil ? ", personal key present" : "") + (note.map { " (\($0))" } ?? "")
        case .signedIn(let scopes): return "signed in, scopes \(scopes.joined(separator: " ")), access ends in \(Int((token?.expiry ?? now) - now)) s"
        case .signInAgain(let why): return "sign in again: \(why)"
        case .working(let text): return text
        case .waiting: return "waiting"
        }
    }

    var isSigningIn: Bool { signInTask != nil }
}

extension Notification.Name { static let posthogSignedIn = Notification.Name("ai-notch.posthog-signed-in") }

/// The sign-in on the main thread, for Setup.
@MainActor
final class PostHogAuthModel: ObservableObject {
    static let shared = PostHogAuthModel()
    @Published private(set) var status: PostHogSignIn = .signedOut
    @Published private(set) var note: String?

    func take(_ status: PostHogSignIn, note: String?) { self.status = status; self.note = note }

    func signIn() { let host = ReleaseBoardStore.config().posthogHost; Task { await PostHogAuth.shared.signIn(host: host) } }
    func cancel() { Task { await PostHogAuth.shared.cancelSignIn() } }
    func reopen() { Task { await PostHogAuth.shared.reopen() } }
    func signOut() { Task { await PostHogAuth.shared.signOut() } }
    func reload() { Task { await PostHogAuth.shared.reload() } }
}
