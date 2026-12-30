import Foundation

// Where a request's token may follow a redirect. URLSession drops `Authorization` on every redirect, so Bitbucket's own
// move of `/diffstat` to another address on the same server went on without it and came back 401. The token goes back on
// for exactly that case: https all the way, the same API host at every hop, and a read. Never for storage links, another
// host, another port or plain http.

public enum RedirectToken {
    /// - Parameters:
    ///   - original: the request as the app made it; - from: the address that answered with the redirect; - to: where it points.
    public static func mayFollow(method: String?, original: URL?, from: URL?, to: URL?, apiHost: String) -> Bool {
        guard ["GET", "HEAD"].contains((method ?? "GET").uppercased()) else { return false }
        return [original, from, to].allSatisfy { isAPI($0, apiHost) }
    }

    private static func isAPI(_ url: URL?, _ apiHost: String) -> Bool {
        guard let url, url.scheme?.lowercased() == "https", let host = url.host()?.lowercased(), !apiHost.isEmpty else { return false }
        return host == apiHost.lowercased() && (url.port ?? 443) == 443 && url.user() == nil && url.password() == nil
    }

    /// The request to send after a redirect: the range and the ETag check stay, the token only where `mayFollow` says so.
    public static func next(_ proposed: URLRequest, from: URL?, original: URLRequest?, apiHost: String) -> URLRequest {
        var next = proposed
        next.setValue(nil, forHTTPHeaderField: "Authorization")
        if let token = original?.value(forHTTPHeaderField: "Authorization"),
           mayFollow(method: proposed.httpMethod, original: original?.url, from: from, to: proposed.url, apiHost: apiHost) {
            next.setValue(token, forHTTPHeaderField: "Authorization")
        }
        for header in ["Range", "If-None-Match"] {
            if let value = original?.value(forHTTPHeaderField: header) { next.setValue(value, forHTTPHeaderField: header) }
        }
        return next
    }

    /// Whether an answer came from another address than the one asked: its 401 says nothing about the token itself.
    public static func wasMoved(asked: URL, answered: URL?) -> Bool {
        guard let answered else { return false }
        return asked.host() != answered.host() || asked.path() != answered.path() || asked.scheme != answered.scheme
    }
}
