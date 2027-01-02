import Foundation
import NotchCore

/// What is left of a Cursor plan, with an API key the user made in Cursor's dashboard and pasted in Setup. The key is
/// exchanged for a short-lived token, and the token reads the current period's usage. Both go to api2.cursor.sh and
/// nowhere else (a redirect is refused), and neither is ever logged, written to a file or put in an error's words.
enum CursorLimitSource {
    static let keyService = "ai-notch.cursor", keyAccount = "api-key"

    /// `CLAUDE_NOTCH_CURSOR_API`: scripts/dev/cursor-stub.py on this Mac, which then gets a made-up key; the Keychain is closed.
    static let stub = StubAddress.read("CLAUDE_NOTCH_CURSOR_API")
    private static var host: String { stub ?? "https://api2.cursor.sh" }

    /// Kept in memory until the key changes: reading it starts /usr/bin/security. No key is not kept: the Keychain may only
    /// have been slow or locked, or the key comes later. Then it is looked for again at the next reading, minutes later.
    nonisolated(unsafe) private static var kept: (key: String, token: String?)?
    /// How often the key changed: what an older key gave is not kept.
    nonisolated(unsafe) private static var changes = 0
    private static let lock = NSLock()
    static var turn: Int { lock.withLock { changes } }
    private static func keep(_ key: String, _ token: String?, turn: Int) { lock.withLock { if changes == turn { kept = (key, token) } } }
    /// The stub's made-up key, or the file it is in (a path), which may come later.
    private static var stubKey: String? {
        guard let key = ProcessInfo.processInfo.environment["CLAUDE_NOTCH_CURSOR_KEY"], key.hasPrefix("/") else { return ProcessInfo.processInfo.environment["CLAUDE_NOTCH_CURSOR_KEY"] }
        return try? String(contentsOfFile: key, encoding: .utf8)
    }
    /// Off the main thread: it can start a process.
    private static func key() -> String? {
        if let kept = lock.withLock({ kept }) { return kept.key }
        let turn = turn
        let key = stub != nil ? stubKey : KeychainItem.read(service: keyService, account: keyAccount)?.secret
        if let key { keep(key, nil, turn: turn) }
        return key
    }
    /// The key was saved or removed.
    static func forget() { lock.withLock { kept = nil; changes += 1 } }

    /// A key could be read once. Off the main thread, like everything here that needs the key.
    static var hasKey: Bool { key() != nil }

    static func read() -> Result<AccountReading, LimitFailure> {
        ask("GetCurrentPeriodUsage").flatMap { $0.status == 200 ? CursorLimits.parse($0.data, at: Date().timeIntervalSince1970) : .failure(.offline) }
    }

    /// What the service said to one question.
    struct Answer: Sendable {
        var status: Int
        var data: Data
        var retryAfter: String?
    }

    /// One question to the dashboard's service, which only reads. Any status but a refused token comes back as it is.
    static func ask(_ method: String, _ body: Data = Data("{}".utf8)) -> Result<Answer, LimitFailure> {
        let turn = turn
        guard let key = key() else { return .failure(.noKey) }
        let deadline = Date().addingTimeInterval(LimitProbe.timeout)
        // A token from before may have run out: then a new one, once.
        for token in [lock.withLock { kept?.token }, nil] {
            var token = token
            if token == nil {
                switch post("/auth/exchange_user_api_key", bearer: key, before: deadline) {
                case .failure(let failure): return .failure(failure)
                case .success(let answer):
                    guard (200...299).contains(answer.status) else { return .failure((400...403).contains(answer.status) ? .badKey : .offline) }
                    guard let fresh = CursorLimits.token(answer.data) else { return .failure(.unreadable) }
                    token = fresh
                    keep(key, fresh, turn: turn)
                }
            }
            switch post("/aiserver.v1.DashboardService/" + method, bearer: token!, body: body, before: deadline) {
            case .failure(let failure): return .failure(failure)
            case .success(let answer):
                if answer.status == 401 { keep(key, nil, turn: turn); continue }
                return .success(answer)
            }
        }
        return .failure(.badKey)
    }

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.waitsForConnectivity = false
        return URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
    }()

    /// No redirect at all: a key must not follow one, not even on the same server.
    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
    }

    private static func post(_ path: String, bearer: String, body: Data = Data("{}".utf8), before deadline: Date) -> Result<Answer, LimitFailure> {
        let left = deadline.timeIntervalSinceNow
        guard left > 0.5, let url = URL(string: host + path) else { return .failure(.noAnswer) }
        var request = URLRequest(url: url, timeoutInterval: left + 1)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("1", forHTTPHeaderField: "connect-protocol-version")
        request.setValue("cli", forHTTPHeaderField: "x-cursor-client-type")
        nonisolated(unsafe) var answer: Result<Answer, LimitFailure> = .failure(.offline)
        let done = DispatchSemaphore(value: 0)
        let task = session.dataTask(with: request) { data, response, _ in
            if let data, let response = response as? HTTPURLResponse {
                answer = .success(Answer(status: response.statusCode, data: data, retryAfter: response.value(forHTTPHeaderField: "retry-after")))
            }
            done.signal()
        }
        task.resume()
        if done.wait(timeout: .now() + left) == .timedOut {
            task.cancel()
            return .failure(.noAnswer)
        }
        return answer
    }
}
