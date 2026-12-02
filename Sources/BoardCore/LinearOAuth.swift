import Foundation

// Sign in with Linear, the pure part. Linear's own OAuth server for its MCP endpoint
// (https://mcp.linear.app): dynamic client registration, PKCE S256, scope `read`. The token is for
// the MCP endpoint, so issues are read through MCP over Streamable HTTP (initialize, tools/list,
// tools/call list_issues), not api.linear.app/graphql. The token, client and parsing types are
// PostHogOAuth's (same OAuth shapes); this file holds Linear's endpoints and the MCP messages.

public enum LinearOAuth {
    public static let host = "https://mcp.linear.app"
    public static let scopes = ["read"]
    public static var registerURL: URL? { URL(string: host + "/register") }
    public static var tokenURL: URL? { URL(string: host + "/token") }
    public static var mcpURL: URL? { URL(string: host + "/mcp") }
    public static let protocolVersion = "2025-06-18"

    public static func authorizeURL(clientId: String, redirect: String, state: String, challenge: String) -> URL? {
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
    public static var toolsListBody: Data? { json(["jsonrpc": "2.0", "id": 2, "method": "tools/list"]) }
    public static func callBody(arguments: [String: Any]) -> Data? {
        json(["jsonrpc": "2.0", "id": 3, "method": "tools/call", "params": ["name": "list_issues", "arguments": arguments] as [String: Any]])
    }

    /// The JSON-RPC message of an answer: plain JSON, or the `data:` line(s) of an event stream.
    public static func message(_ data: Data) -> [String: Any]? {
        if let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] { return object }
        let text = String(decoding: data, as: UTF8.self)
        for line in text.split(whereSeparator: \.isNewline) where line.hasPrefix("data:") {
            let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            if let object = (try? JSONSerialization.jsonObject(with: Data(payload.utf8))) as? [String: Any], object["result"] != nil || object["error"] != nil { return object }
        }
        return nil
    }

    /// The arguments for `list_issues`, from the tool's own schema: the issues assigned to "me" in
    /// a started state. Nil when the schema has no `assignee`.
    public static func arguments(toolsList data: Data) -> [String: Any]? {
        guard let tools = (message(data)?["result"] as? [String: Any])?["tools"] as? [[String: Any]],
              let tool = tools.first(where: { $0["name"] as? String == "list_issues" }),
              let properties = (tool["inputSchema"] as? [String: Any])?["properties"] as? [String: Any],
              properties["assignee"] != nil else { return nil }
        var arguments: [String: Any] = ["assignee": "me"]
        if properties["state"] != nil { arguments["state"] = "started" }
        if properties["limit"] != nil { arguments["limit"] = 50 }
        if properties["orderBy"] != nil { arguments["orderBy"] = "updatedAt" }
        return arguments
    }

    /// The issues of a `tools/call` answer: the tool's text is JSON (`issues`, or a bare array).
    public static func parseIssues(callAnswer data: Data) -> [LinearIssue]? {
        guard let result = message(data)?["result"] as? [String: Any], result["isError"] as? Bool != true,
              let content = result["content"] as? [[String: Any]] else { return nil }
        for item in content {
            guard let text = item["text"] as? String, let payload = try? JSONSerialization.jsonObject(with: Data(text.utf8)) else { continue }
            let nodes = (payload as? [String: Any])?["issues"] as? [[String: Any]] ?? payload as? [[String: Any]]
            guard let nodes else { continue }
            return nodes.compactMap { node in
                guard let id = node["identifier"] as? String ?? node["id"] as? String, id.contains("-"), let title = node["title"] as? String else { return nil }
                return LinearIssue(identifier: id, title: title, url: node["url"] as? String ?? "",
                                   branchName: node["gitBranchName"] as? String ?? node["branchName"] as? String)
            }
        }
        return nil
    }
}
