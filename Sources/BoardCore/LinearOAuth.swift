import Foundation

// Sign in with Linear, the pure part. Linear's own OAuth server for its MCP endpoint
// (https://mcp.linear.app): dynamic client registration, PKCE S256, scope `read`. The token is for
// the MCP endpoint, so issues are read through MCP over Streamable HTTP (initialize, tools/list,
// tools/call; see LinearReader), not api.linear.app/graphql. The token, client and parsing types are
// PostHogOAuth's (same OAuth shapes); this file holds Linear's endpoints and the MCP messages.

public enum LinearOAuth {
    public static let host = "https://mcp.linear.app"
    /// Read access only. Nothing else is ever asked for.
    public static let scopes = ["read"]
    // Each address takes the host, so a test can put its own server in Linear's place.
    public static func registerURL(_ host: String = host) -> URL? { URL(string: host + "/register") }
    public static func tokenURL(_ host: String = host) -> URL? { URL(string: host + "/token") }
    public static func mcpURL(_ host: String = host) -> URL? { URL(string: host + "/mcp") }

    /// What Linear granted beyond reading (empty when it gave just that). The pane shows it.
    public static func beyondRead(_ granted: [String]) -> [String] { granted.filter { !scopes.contains($0) } }
    public static let protocolVersion = "2025-06-18"

    public static func authorizeURL(host: String = host, clientId: String, redirect: String, state: String, challenge: String) -> URL? {
        guard var components = URLComponents(string: host + "/authorize") else { return nil }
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

    public static func registrationBody(redirects: [String]) -> Data? {
        let body: [String: Any] = [
            "client_name": PostHogOAuth.clientName, "redirect_uris": redirects,
            "grant_types": ["authorization_code", "refresh_token"], "response_types": ["code"],
            "token_endpoint_auth_method": "none", "scope": scopes.joined(separator: " "),
        ]
        return try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
    }

    // MARK: MCP messages

    private static func json(_ object: [String: Any]) -> Data? { try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) }

    public static var initializeBody: Data? {
        json(["jsonrpc": "2.0", "id": 1, "method": "initialize", "params": [
            "protocolVersion": protocolVersion, "capabilities": [String: Any](),
            "clientInfo": ["name": "ai-notch", "version": "1"]] as [String: Any]])
    }
    public static var initializedBody: Data? { json(["jsonrpc": "2.0", "method": "notifications/initialized"]) }
    public static func toolsListBody(cursor: String? = nil) -> Data? {
        var body: [String: Any] = ["jsonrpc": "2.0", "id": 2, "method": "tools/list"]
        if let cursor { body["params"] = ["cursor": cursor] }
        return json(body)
    }
    /// The only tools AI Notch can call: all of them read. A call takes this type, not a name, so nothing
    /// that changes an issue can be sent.
    public enum Tool: String, CaseIterable, Sendable {
        case listIssues = "ListIssues"
        case currentUser = "GetCurrentUser"
        /// The issue list before Linear renamed it.
        case oldListIssues = "list_issues"
    }
    public static func callBody(tool: Tool, arguments: [String: Any]) -> Data? {
        json(["jsonrpc": "2.0", "id": 3, "method": "tools/call", "params": ["name": tool.rawValue, "arguments": arguments] as [String: Any]])
    }

    /// The JSON-RPC message of an answer: plain JSON, or an event of an event stream.
    public static func message(_ data: Data) -> [String: Any]? {
        if let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] { return object }
        func reply(_ payload: Data) -> [String: Any]? {
            guard let object = (try? JSONSerialization.jsonObject(with: payload)) as? [String: Any], object["result"] != nil || object["error"] != nil else { return nil }
            return object
        }
        for event in events(data) {
            // The lines of one event belong together; a server that leaves out the blank line between two is read line by line.
            if let object = reply(Data(event.joined(separator: [0x0A]))) { return object }
            for line in event { if let object = reply(line) { return object } }
        }
        return nil
    }

    /// The `data:` lines of each event. A line ends only at CR, LF or both: JSON may hold U+2028 and the
    /// like as they are, and splitting there would cut a message in two.
    private static func events(_ data: Data) -> [[Data]] {
        var out: [[Data]] = [], event: [Data] = [], line = Data(), afterCR = false
        let field = Data("data:".utf8)
        func endLine() {
            if line.isEmpty { if !event.isEmpty { out.append(event); event = [] } }
            else if line.starts(with: field) { event.append(Data(line.dropFirst(field.count))) }
            line = Data()
        }
        for byte in data {
            let crlf = byte == 0x0A && afterCR
            afterCR = byte == 0x0D
            if crlf { continue }
            if byte == 0x0A || byte == 0x0D { endLine() } else { line.append(byte) }
        }
        endLine()
        return event.isEmpty ? out : out + [event]
    }
}
