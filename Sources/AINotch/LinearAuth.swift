import AppKit
import BoardCore
import Foundation
import Security

// Sign in with Linear: the same round trip as Sign in with Datadog (DatadogAuth.swift). Dynamic
// Client Registration of a public client, the code with PKCE S256, a single-use listener on
// 127.0.0.1, and the code exchanged for an access token and a refresh token. The pure parts (PKCE,
// the requests, the parsing, which credential wins) are BoardCore's LinearOAuth, unit-tested.
//
// Tokens and the registered client live in one Keychain item: service `ai-notch.linear`, account
// `oauth`. The pasted personal key is the same service, account `api-key`, and stays as the
// fallback. No token, code, verifier or secret ever reaches a log.

/// Where Linear is: the real server, or (tests only) scripts/dev/linear-stub.py on this Mac.
enum LinearEndpoint {
    private static var env: [String: String] { ProcessInfo.processInfo.environment }
    /// CLAUDE_NOTCH_LINEAR_STUB: a server on 127.0.0.1, nothing else.
    static let stub: String? = StubAddress.read("CLAUDE_NOTCH_LINEAR_STUB")
    static var host: String { stub ?? LinearOAuth.host }
    /// With a stub, the sign-in and the last list are files in this folder; the Keychain is never used.
    static var testDir: URL? { stub == nil ? nil : env["CLAUDE_NOTCH_LINEAR_DIR"]?.nonEmpty.map { URL(fileURLWithPath: $0) } }
    /// With a stub, the sign-in page's address is appended to this file; no browser opens.
    static var testBrowser: String? { stub == nil ? nil : env["CLAUDE_NOTCH_LINEAR_TEST_BROWSER"]?.nonEmpty }

    /// The last list Linear gave. Only the installed app (or a test, in its own folder) keeps one.
    static var lastGoodFile: URL? {
        if stub != nil { return testDir?.appendingPathComponent("linear-last.json") }
        return KeychainGuard.blocked ? nil : FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/notch/linear-last.json")
    }
}

enum LinearStore {
    static let service = "ai-notch.linear"
    static let account = "oauth"
    static let keyAccount = "api-key"

    private static var testFile: URL? { LinearEndpoint.testDir?.appendingPathComponent("token.json") }

    static func load() -> PostHogOAuth.Token? {
        if LinearEndpoint.stub != nil { return testFile.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode(PostHogOAuth.Token.self, from: $0) } }
        return KeychainBlob.read(service: service, account: account).flatMap { try? JSONDecoder().decode(PostHogOAuth.Token.self, from: $0) }
    }

    @discardableResult
    static func save(_ token: PostHogOAuth.Token) -> Bool {
        guard let data = try? JSONEncoder().encode(token) else { return false }
        if LinearEndpoint.stub != nil { return testFile.map { (try? data.write(to: $0, options: .atomic)) != nil } ?? false }
        let status = KeychainBlob.write(data, service: service, account: account, label: "AI Notch: Linear sign-in")
        if status != errSecSuccess { noteBuildLog("linear: could not save the sign-in to the Keychain (OSStatus \(status))") }
        return status == errSecSuccess
    }

    static func delete() {
        if LinearEndpoint.stub != nil { testFile.map { try? FileManager.default.removeItem(at: $0) }; return }
        KeychainBlob.delete(service: service, account: account)
    }

    /// The pasted key: account `api-key`, else an item of the service that is not the sign-in.
    /// The any-account lookup runs only when there is no sign-in item: it goes through
    /// /usr/bin/security, which the app-made sign-in item does not trust, so it would prompt.
    nonisolated static func personalKey() -> String? {
        if LinearEndpoint.stub != nil { return nil }
        if let found = KeychainItem.read(service: service, account: keyAccount) { return found.secret }
        guard KeychainBlob.read(service: service, account: account) == nil else { return nil }
        if let found = KeychainItem.read(service: service), found.account != account { return found.secret }
        return nil
    }
}

/// The sign-in's state, for Setup.
enum LinearSignIn: Equatable, Sendable {
    case signedOut
    case working(String)
    case waiting
    case signedIn(scopes: [String])
    case signInAgain(String)
}

/// What a Linear request came back with.
struct LinearReply: Sendable {
    var data: Data?
    var status: Int = 0
    /// A short reason when there is no data.
    var problem: String?
    /// No sign-in and no key.
    var needsSignIn = false
    /// The MCP session the server opened (Mcp-Session-Id), if any.
    var session: String?
}

actor LinearAuth {
    static let shared = LinearAuth()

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
    /// The last reason logged for a read this version does not understand.
    private var lastChange: String?

    private var now: Double { Date().timeIntervalSince1970 }

    // MARK: State

    private func ensureLoaded() {
        guard !loaded else { return }
        loaded = true
        token = LinearStore.load()
        publish()
    }

    func reload() { loaded = false; ensureLoaded(); publish() }

    private func derived() -> LinearSignIn {
        guard let token else { return .signedOut }
        if let ended = token.ended { return .signInAgain(ended) }
        return .signedIn(scopes: token.scopes)
    }

    private func publish(_ next: LinearSignIn? = nil) {
        let status = next ?? derived(), note = self.note
        DispatchQueue.main.async { MainActor.assumeIsolated { LinearAuthModel.shared.take(status, note: note) } }
    }

    // MARK: Requests with the right credential

    /// Sends `request` with the sign-in's access token (renewed first when it ends soon; once more
    /// after a 401), else the pasted key. The request carries no Authorization yet.
    func send(_ request: URLRequest, host: String) async -> LinearReply {
        ensureLoaded()
        var request = request
        let usable = token.flatMap { $0.host == host ? $0 : nil }
        // Only the sign-in goes through here (MCP); a pasted key is read through GraphQL by the board.
        switch PostHogOAuth.source(token: usable, key: nil) {
        case .none, .personalKey:
            if let ended = usable?.ended { return LinearReply(problem: ended, needsSignIn: true) }
            return LinearReply(needsSignIn: true)
        case .oauth:
            guard var access = await accessToken() else {
                if let ended = token?.ended { return LinearReply(problem: ended, needsSignIn: true) }
                return LinearReply(problem: "sign-in not renewed")
            }
            for attempt in 0..<2 {
                request.setValue("Bearer \(access)", forHTTPHeaderField: "Authorization")
                let reply = await Self.perform(request, rejected: "sign-in rejected")
                guard reply.status == 401, attempt == 0 else { return reply }
                guard let next = await unauthorized(access: access) else { return reply }
                access = next
            }
            return LinearReply(problem: "sign-in rejected")
        }
    }

    private static func perform(_ request: URLRequest, rejected: String) async -> LinearReply {
        guard let (data, response) = try? await BuildHTTP.session.data(for: request), let http = response as? HTTPURLResponse else {
            return LinearReply(problem: "no answer")
        }
        if http.statusCode == 401 || http.statusCode == 403 { return LinearReply(status: http.statusCode, problem: rejected) }
        guard (200..<300).contains(http.statusCode) else { return LinearReply(status: http.statusCode, problem: "HTTP \(http.statusCode)") }
        return LinearReply(data: data, status: http.statusCode, session: http.value(forHTTPHeaderField: "Mcp-Session-Id"))
    }

    /// My issues through MCP over Streamable HTTP; nil when nothing was ever signed in (the board then
    /// uses the pasted key). An ended sign-in is said as such, not read as "no sign-in".
    func readIssues() async -> LinearReadResult? {
        ensureLoaded()
        guard let token, token.host == LinearEndpoint.host, let url = LinearOAuth.mcpURL(LinearEndpoint.host) else { return nil }
        if let ended = token.ended { return .signInEnded(ended) }
        var shape = LinearShape()
        let result = await LinearReader.read(shape: &shape) { body, session in
            let reply = await self.send(Self.request(url, body, session), host: LinearEndpoint.host)
            return Self.answer(reply, ended: await self.signInEnded())
        }
        // Why this version cannot read Linear: once for each way it fails, not at every refresh.
        if case .changed(let why) = result {
            let line = "linear: \(why); \(shape.line)"
            if line != lastChange { lastChange = line; noteBuildLog(line) }
        } else if case .issues = result { lastChange = nil }
        return result
    }

    private func signInEnded() -> Bool { token.map { $0.ended != nil } ?? true }

    private static func request(_ url: URL, _ body: Data?, _ session: String?) -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        request.setValue(LinearOAuth.protocolVersion, forHTTPHeaderField: "MCP-Protocol-Version")
        if let session { request.setValue(session, forHTTPHeaderField: "Mcp-Session-Id") }
        request.httpBody = body
        return request
    }

    /// A reply as the reader takes it. A 401 counts as an ended sign-in only when the sign-in really ended:
    /// a renewal that failed for now may pass on its own.
    private static func answer(_ reply: LinearReply, ended: Bool) -> LinearAnswer {
        LinearAnswer(data: reply.data, problem: reply.problem, signInEnded: reply.needsSignIn || (reply.status == 401 && ended), session: reply.session)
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
            end("Linear refused the sign-in (401) right after it was issued. Sign in again.")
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
            end("Linear gave no refresh token, so the sign-in lasted an hour.")
            return nil
        }
        guard let url = LinearOAuth.tokenURL(LinearEndpoint.host) else { return nil }
        let answer = await tokenRequest(url, PostHogOAuth.refreshForm(clientId: current.clientId, refresh: current.refresh))
        // A new sign-in (or a sign-out) while this renewal was on its way wins: the old one's answer is dropped.
        guard let token, token.signedInAt == current.signedInAt else { return self.token?.access }
        switch answer {
        case .success(let issued):
            let next = PostHogOAuth.renewed(current, with: issued, now: now)
            self.token = next
            issuedAt = now
            LinearStore.save(next)
            noteBuildLog("linear: sign-in renewed (\(Int(issued.expiresIn / 60)) min)")
            publish()
            return next.access
        case .failure(.transient(let why)):
            refreshFailedAt = now
            noteBuildLog("linear: renewing the sign-in failed for now: \(why)")
            return now < current.expiry ? current.access : nil
        case .failure(.invalidClient):
            end("AI Notch's registration in Linear is gone. Sign in again; it registers anew.")
            return nil
        case .failure(.invalidGrant):
            end("Your Linear sign-in ended (expired or revoked).")
            return nil
        case .failure(.refused(let why)):
            end("Linear refused to renew the sign-in: \(why)")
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
        LinearStore.save(current)
        noteBuildLog("linear: sign-in ended: \(why)")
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
        LinearStore.delete()
        LinearEndpoint.lastGoodFile.map { try? FileManager.default.removeItem(at: $0) }
        DispatchQueue.main.async { NotificationCenter.default.post(name: .linearSignedOut, object: nil) }
        token = nil
        note = "Signed out on this Mac. To revoke it in Linear too: Settings → User → Authorized apps."
        noteBuildLog("linear: signed out")
        publish()
    }

    private func runSignIn(host: String) async {
        defer { signInTask = nil; callback = nil; authorizeURL = nil; publish() }
        ensureLoaded()
        var retried = false
        // A registration lives in the stored blob: reused while it names the redirect and host.
        var registered: PostHogOAuth.Client? = token.flatMap { $0.host == host && !$0.clientId.isEmpty ? PostHogOAuth.Client(clientId: $0.clientId, redirectUris: $0.redirectUris) : nil }
        while !Task.isCancelled {
            publish(.working("Opening Linear…"))
            let state = PostHogOAuth.random(24)
            let verifier = PostHogOAuth.random(96)
            guard let listener = LoopbackCallback.bind(ports: PostHogOAuth.ports, state: state, brand: "Linear")
                ?? LoopbackCallback.bind(ports: [0], state: state, brand: "Linear") else {
                note = "No free port on 127.0.0.1 for Linear's answer."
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
                    noteBuildLog("linear: registered AI Notch (\(new.redirectUris.count) loopback redirect\(new.redirectUris.count == 1 ? "" : "s"))")
                case .failure(let failure):
                    listener.cancel()
                    if Task.isCancelled { return }
                    note = failure.message
                    noteBuildLog("linear: registration failed: \(failure.message)")
                    return
                }
            }
            guard let client, let url = LinearOAuth.authorizeURL(host: host, clientId: client.clientId, redirect: redirect, state: state, challenge: PostHogOAuth.challenge(verifier)) else { listener.cancel(); return }
            authorizeURL = url
            noteBuildLog("linear: sign-in waiting for the browser on 127.0.0.1:\(listener.port)")
            await Self.open(url)
            publish(.waiting)
            let outcome = await listener.wait(timeout: 300)
            listener.cancel()
            callback = nil
            authorizeURL = nil
            switch outcome {
            case .cancelled:
                noteBuildLog("linear: sign-in cancelled")
                return
            case .timedOut:
                note = "No answer from the browser in 5 minutes. Sign in to try again."
                noteBuildLog("linear: sign-in timed out")
                return
            case .answer(let answer):
                if let error = answer.error {
                    if ["invalid_client", "unauthorized_client"].contains(error), !retried {
                        retried = true
                        registered = nil
                        noteBuildLog("linear: Linear no longer knows the client (\(error)); registering again")
                        continue
                    }
                    note = error == "access_denied" ? "Access was not allowed in Linear." : "Linear said \(error)\(answer.errorDescription.map { ": \($0)" } ?? "")."
                    noteBuildLog("linear: sign-in refused in the browser: \(error)")
                    return
                }
                guard let code = answer.code, let tokenURL = LinearOAuth.tokenURL(LinearEndpoint.host) else { return }
                publish(.working("Finishing…"))
                switch await tokenRequest(tokenURL, PostHogOAuth.codeForm(clientId: client.clientId, code: code, redirect: redirect, verifier: verifier)) {
                case .success(let issued):
                    let signedIn = PostHogOAuth.Token(access: issued.access, refresh: issued.refresh ?? "", expiry: now + issued.expiresIn,
                                                      scopes: issued.scopes ?? LinearOAuth.scopes, clientId: client.clientId, host: host,
                                                      redirectUris: client.redirectUris, signedInAt: now)
                    token = signedIn
                    issuedAt = now
                    refreshFailedAt = -.infinity
                    note = LinearStore.save(signedIn) ? nil : "Signed in, but the Keychain did not keep it; it lasts until AI Notch quits."
                    noteBuildLog("linear: signed in (scopes \(signedIn.scopes.joined(separator: " "))\(issued.refresh == nil ? ", no refresh token" : ""))")
                    DispatchQueue.main.async { NotificationCenter.default.post(name: .linearSignedIn, object: nil) }
                    return
                case .failure(.invalidClient) where !retried:
                    retried = true
                    registered = nil
                    noteBuildLog("linear: the token endpoint does not know the client; registering again")
                    continue
                case .failure(let failure):
                    if Task.isCancelled { return }
                    note = "Signing in failed: \(failure.message)"
                    noteBuildLog("linear: code exchange failed: \(failure.message)")
                    return
                }
            }
        }
    }

    private static func open(_ url: URL) async {
        if LinearEndpoint.stub != nil { return StubAddress.browse(url, file: LinearEndpoint.testBrowser) }
        await MainActor.run { _ = SafeLink.open(url, for: .linear) }
    }

    // MARK: Network

    private func register(host: String, redirects: [String]) async -> Result<PostHogOAuth.Client, PostHogOAuth.Failure> {
        guard let url = LinearOAuth.registerURL(host), let body = LinearOAuth.registrationBody(redirects: redirects) else { return .failure(.refused("no registration URL")) }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = body
        guard let (data, response) = try? await session.data(for: request), let http = response as? HTTPURLResponse else {
            return .failure(.transient("Linear did not answer the registration."))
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
            return .failure(.transient("Linear did not answer."))
        }
        return PostHogOAuth.parseToken(status: http.statusCode, data: data)
    }

    /// `--linear-auth status`: the state in words, never a token.
    func describe() -> String {
        ensureLoaded()
        switch derived() {
        case .signedOut: return "signed out" + (LinearStore.personalKey() != nil ? ", personal key present" : "") + (note.map { " (\($0))" } ?? "")
        case .signedIn(let scopes): return "signed in, scopes \(scopes.joined(separator: " ")), access ends in \(Int((token?.expiry ?? now) - now)) s"
        case .signInAgain(let why): return "sign in again: \(why)"
        case .working(let text): return text
        case .waiting: return "waiting"
        }
    }

    var isSigningIn: Bool { signInTask != nil }
}

extension Notification.Name {
    static let linearSignedIn = Notification.Name("ai-notch.linear-signed-in")
    static let linearSignedOut = Notification.Name("ai-notch.linear-signed-out")
}

/// The sign-in on the main thread, for Setup.
@MainActor
final class LinearAuthModel: ObservableObject {
    static let shared = LinearAuthModel()
    @Published private(set) var status: LinearSignIn = .signedOut
    @Published private(set) var note: String?

    func take(_ status: LinearSignIn, note: String?) { self.status = status; self.note = note }

    /// `--linear offer` in a preview: shows the one-time offer.
    nonisolated(unsafe) static var previewOffer = false

    func signIn() { let host = LinearEndpoint.host; Task { await LinearAuth.shared.signIn(host: host) } }
    func cancel() { Task { await LinearAuth.shared.cancelSignIn() } }
    func reopen() { Task { await LinearAuth.shared.reopen() } }
    func signOut() { Task { await LinearAuth.shared.signOut() } }
    func reload() { Task { await LinearAuth.shared.reload() } }
}
