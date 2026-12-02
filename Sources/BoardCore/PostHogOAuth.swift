import CryptoKit
import Foundation

// Sign in with PostHog, the pure part: PKCE, the registration (RFC 7591) and token requests, the
// authorize URL, the parsing of the answers, and which credential a request uses. No network, no
// Keychain: the app's PostHogAuth does those, and this is what the unit tests stub.

public enum PostHogOAuth {
    /// Read only and minimal: HogQL (query:read), the feature flags, the project's name. openid
    /// is asked for because PostHog's server lists it; refresh tokens come with the code either way.
    public static let scopes = ["feature_flag:read", "openid", "project:read", "query:read"]
    public static let clientName = "AI Notch"
    /// The loopback ports tried for the browser's answer; any free port when all are taken.
    public static let ports: [UInt16] = [8000, 8080, 8888, 9000]
    public static let callbackPath = "/oauth/callback"
    /// The access token is renewed this long before it ends.
    public static let renewBefore: Double = 300

    public static func redirect(_ port: UInt16) -> String { "http://127.0.0.1:\(port)\(callbackPath)" }

    /// `host` is the API host from builds.json (https://eu.posthog.com).
    public static func registerURL(_ host: String) -> URL? { URL(string: host + "/oauth/register/") }
    public static func tokenURL(_ host: String) -> URL? { URL(string: host + "/oauth/token/") }
    public static func authorizeURL(host: String, clientId: String, redirect: String, state: String, challenge: String) -> URL? {
        guard var components = URLComponents(string: host + "/oauth/authorize/") else { return nil }
        components.queryItems = [
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "client_id", value: clientId),
            URLQueryItem(name: "redirect_uri", value: redirect),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "scope", value: scopes.joined(separator: " ")),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
        ]
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return components.url
    }

    // MARK: PKCE

    public static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// URL-safe base64 of `count` random bytes (a state, a verifier).
    public static func random(_ count: Int) -> String {
        var generator = SystemRandomNumberGenerator()
        return base64URL(Data((0..<count).map { _ in UInt8.random(in: 0...255, using: &generator) }))
    }

    /// PKCE S256: BASE64URL(SHA256(verifier)).
    public static func challenge(_ verifier: String) -> String {
        base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
    }

    // MARK: Requests

    /// A public client (no secret) with loopback redirects.
    public static func registrationBody(redirects: [String]) -> Data? {
        let body: [String: Any] = [
            "client_name": clientName, "redirect_uris": redirects,
            "grant_types": ["authorization_code", "refresh_token"], "response_types": ["code"],
            "token_endpoint_auth_method": "none", "scope": scopes.joined(separator: " "),
        ]
        return try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
    }

    public static func formBody(_ items: [(String, String)]) -> Data {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return Data(items.map { "\($0.0)=\($0.1.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")" }.joined(separator: "&").utf8)
    }

    public static func codeForm(clientId: String, code: String, redirect: String, verifier: String) -> [(String, String)] {
        [("grant_type", "authorization_code"), ("client_id", clientId), ("code", code), ("redirect_uri", redirect), ("code_verifier", verifier)]
    }

    public static func refreshForm(clientId: String, refresh: String) -> [(String, String)] {
        [("grant_type", "refresh_token"), ("client_id", clientId), ("refresh_token", refresh)]
    }

    // MARK: Answers

    public struct Client: Codable, Equatable, Sendable {
        public var clientId: String
        public var redirectUris: [String]
        public init(clientId: String, redirectUris: [String]) { self.clientId = clientId; self.redirectUris = redirectUris }
        enum CodingKeys: String, CodingKey { case clientId = "client_id", redirectUris = "redirect_uris" }
    }

    public enum Failure: Error, Equatable, Sendable {
        case invalidClient(String)
        case invalidGrant(String)
        /// Another 4xx: ends a renewal too.
        case refused(String)
        /// Offline, 429, 5xx: tried again later.
        case transient(String)
        public var message: String {
            switch self {
            case .invalidClient(let t), .invalidGrant(let t), .refused(let t), .transient(let t): return t
            }
        }
    }

    public struct Issued: Equatable, Sendable {
        public var access: String
        public var refresh: String?
        public var expiresIn: Double
        public var scopes: [String]?
    }

    /// An OAuth error (`error`, `error_description`) in one short line; never a token.
    public static func errorText(_ object: [String: Any]) -> String? {
        var parts: [String] = []
        if let error = object["error"] as? String { parts.append(error) }
        if let description = object["error_description"] as? String { parts.append(description) }
        let line = parts.joined(separator: ": ").split(whereSeparator: \.isNewline).joined(separator: " ")
        return line.isEmpty ? nil : String(line.prefix(200))
    }

    public static func parseRegistration(status: Int, data: Data, redirects: [String]) -> Result<Client, Failure> {
        let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        guard (200..<300).contains(status), let id = object["client_id"] as? String, !id.isEmpty else {
            let text = "PostHog refused to register AI Notch (HTTP \(status)\(errorText(object).map { ": \($0)" } ?? ""))."
            return .failure(status == 429 || status >= 500 ? .transient(text) : .refused(text))
        }
        return .success(Client(clientId: id, redirectUris: object["redirect_uris"] as? [String] ?? redirects))
    }

    public static func parseToken(status: Int, data: Data) -> Result<Issued, Failure> {
        let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        if (200..<300).contains(status) {
            guard let access = object["access_token"] as? String, !access.isEmpty else { return .failure(.transient("PostHog answered without a token.")) }
            let expiresIn = (object["expires_in"] as? NSNumber)?.doubleValue ?? 3600
            let scopes = (object["scope"] as? String)?.split(separator: " ").map(String.init).filter { !$0.isEmpty }
            let refresh = (object["refresh_token"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            return .success(Issued(access: access, refresh: refresh, expiresIn: max(60, expiresIn), scopes: scopes?.isEmpty == false ? scopes : nil))
        }
        let code = object["error"] as? String ?? ""
        let text = errorText(object).map { "\($0) (HTTP \(status))" } ?? "HTTP \(status)"
        if code == "invalid_client" || code == "unauthorized_client" { return .failure(.invalidClient(text)) }
        if code == "invalid_grant" { return .failure(.invalidGrant(text)) }
        if status == 429 || status >= 500 { return .failure(.transient(text)) }
        return .failure(.refused(text))
    }

    // MARK: Which credential

    /// The stored sign-in: tokens and the registered client in one Keychain blob.
    public struct Token: Codable, Equatable, Sendable {
        public var access: String
        public var refresh: String
        /// When the access token ends (seconds since 1970).
        public var expiry: Double
        public var scopes: [String]
        public var clientId: String
        public var host: String
        public var redirectUris: [String]
        public var signedInAt: Double
        /// PostHog refused the refresh token: why, so "Sign in again" survives a restart.
        public var ended: String?

        public init(access: String, refresh: String, expiry: Double, scopes: [String], clientId: String, host: String,
                    redirectUris: [String], signedInAt: Double, ended: String? = nil) {
            self.access = access; self.refresh = refresh; self.expiry = expiry; self.scopes = scopes; self.clientId = clientId
            self.host = host; self.redirectUris = redirectUris; self.signedInAt = signedInAt; self.ended = ended
        }

        enum CodingKeys: String, CodingKey {
            case access, refresh, expiry, scopes, host, ended
            case clientId = "client_id", redirectUris = "redirect_uris", signedInAt = "signed_in_at"
        }

        /// Time to renew: the access token ends within five minutes (or is gone).
        public func needsRefresh(now: Double) -> Bool { access.isEmpty || now >= expiry - PostHogOAuth.renewBefore }
    }

    /// The token after a renewal answer (the refresh token rotates when PostHog sends a new one).
    public static func renewed(_ token: Token, with issued: Issued, now: Double) -> Token {
        var next = token
        next.access = issued.access
        if let refresh = issued.refresh { next.refresh = refresh }
        next.expiry = now + issued.expiresIn
        if let scopes = issued.scopes { next.scopes = scopes }
        return next
    }

    public enum Source: Equatable, Sendable { case oauth, personalKey, none }

    /// The sign-in wins; a personal key is the fallback (also after the sign-in ended).
    public static func source(token: Token?, key: String?) -> Source {
        if let token, token.ended == nil, !token.refresh.isEmpty || !token.access.isEmpty { return .oauth }
        return key.map { $0.isEmpty ? .none : .personalKey } ?? .none
    }
}
