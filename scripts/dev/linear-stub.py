#!/usr/bin/env python3
"""A stand-in for Linear's MCP server and its sign-in, on 127.0.0.1 only.

    python3 linear-stub.py <state.json> <port> <requests.log>

    POST /register, GET /authorize, POST /token     the sign-in (PKCE S256 checked)
    POST /mcp                                       initialize, tools/list, tools/call

The state file is read on every request:
    "tools": "new" | "old" | "changed"      which tools it lists
    "count": 120                            how many issues are assigned
    "mcp": "ok" | "error" | "unauthorized"  a 500, or a 401, for every MCP call
    "refresh": "ok" | "refused"             what a renewal gets
    "consent": "allow" | "deny"             the browser step
    "grant": "read"                         the scopes it grants
    "refuseSelect": false                   true: a call with "select" is refused
    "shape": "page"                         how the renamed tools answer: "page" as Linear does now (the data in
                                            structuredContent, words in the text, page.hasMore and no count),
                                            "text" as JSON text with totalCount, "words" with words alone
    "wire": "json" | "stream"               plain JSON, or an event stream with U+2028 in a title

The log has one line per request: path, scope asked for, MCP method and tool. No code or token.
"""
import base64
import hashlib
import json
import secrets
import sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlencode, urlparse

STATE, PORT, LOG = sys.argv[1], int(sys.argv[2]), sys.argv[3]
codes, access, refresh = {}, set(), set()


def state():
    with open(STATE) as f:
        return json.load(f)


def log(**line):
    with open(LOG, "a") as f:
        f.write(json.dumps(line) + "\n")


TOOLS = {
    "new": [{"name": "CreateIssue", "inputSchema": {"properties": {"title": {}}}},
            {"name": "GetCurrentUser", "inputSchema": {"properties": {}}},
            {"name": "ListIssues", "inputSchema": {"required": ["view"], "properties": {"view": {}, "limit": {}, "skip": {}, "orderBy": {}, "select": {}}}}],
    "old": [{"name": "list_issues", "inputSchema": {"properties": {"assignee": {}, "limit": {}, "cursor": {}}}}],
    "changed": [{"name": "FindIssues", "inputSchema": {"properties": {"query": {}}}}],
}


def issue(i):
    return {"id": f"00000000-0000-4000-8000-{i:012}", "identifier": f"ENG-{i}", "title": f"Sample\u2028{i}", "status": "In Progress", "priority": "High", "updatedAt": "2026-12-20T10:00:00.000Z"}


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def reply(self, status, body=None, headers=None):
        data = b"" if body is None else json.dumps(body).encode()
        self.send_response(status)
        for k, v in (headers or {}).items():
            self.send_header(k, v)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def message(self, body, headers=None):
        """A JSON-RPC answer, as `wire` says."""
        if state().get("wire") != "stream":
            return self.reply(200, body, headers)
        data = ("event: message\r\ndata: " + json.dumps(body, ensure_ascii=False) + "\r\n\r\n").encode()
        self.send_response(200)
        for k, v in (headers or {}).items():
            self.send_header(k, v)
        self.send_header("Content-Type", "text/event-stream")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def body(self):
        return self.rfile.read(int(self.headers.get("Content-Length") or 0))

    def do_GET(self):
        url, s = urlparse(self.path), state()
        q = {k: v[0] for k, v in parse_qs(url.query).items()}
        if url.path != "/authorize":
            return self.reply(404)
        log(path="/authorize", scope=q.get("scope"))
        out = {"state": q["state"]}
        if s.get("consent", "allow") == "deny":
            out["error"] = "access_denied"
        else:
            out["code"] = secrets.token_hex(8)
            codes[out["code"]] = q["code_challenge"]
        self.reply(302, headers={"Location": q["redirect_uri"] + "?" + urlencode(out)})

    def do_POST(self):
        s, raw = state(), self.body()
        if self.path == "/register":
            asked = json.loads(raw)
            log(path="/register", scope=asked.get("scope"))
            return self.reply(201, {"client_id": "client-" + secrets.token_hex(4), "redirect_uris": asked["redirect_uris"]})
        if self.path == "/token":
            form = {k: v[0] for k, v in parse_qs(raw.decode()).items()}
            log(path="/token", grant=form.get("grant_type"))
            if form.get("grant_type") == "authorization_code":
                digest = base64.urlsafe_b64encode(hashlib.sha256(form["code_verifier"].encode()).digest()).rstrip(b"=").decode()
                if codes.pop(form.get("code"), None) != digest:
                    return self.reply(400, {"error": "invalid_grant"})
            elif form.get("refresh_token") not in refresh or s.get("refresh") == "refused":
                return self.reply(400, {"error": "invalid_grant"})
            a, r = secrets.token_hex(16), secrets.token_hex(16)
            access.add(a)
            refresh.add(r)
            return self.reply(200, {"access_token": a, "refresh_token": r, "expires_in": s.get("ttl", 3600), "scope": s.get("grant", "read")})
        if self.path != "/mcp":
            return self.reply(404)
        message = json.loads(raw)
        params = message.get("params") or {}
        log(path="/mcp", method=message.get("method"), tool=params.get("name"), skip=(params.get("arguments") or {}).get("skip"))
        token = (self.headers.get("Authorization") or "").removeprefix("Bearer ")
        if token not in access or s.get("mcp") == "unauthorized":
            return self.reply(401, {})
        if s.get("mcp") == "error":
            return self.reply(500, {})
        method = message.get("method")
        if method == "initialize":
            return self.message({"id": 1, "result": {"protocolVersion": params.get("protocolVersion"), "capabilities": {"tools": {}},
                                                     "serverInfo": {"name": "stub", "version": "1"}}}, {"Mcp-Session-Id": "stub"})
        if method == "notifications/initialized":
            return self.reply(202, {})
        kind = s.get("tools", "new")
        if method == "tools/list":
            return self.message({"id": 2, "result": {"tools": TOOLS[kind]}})
        name, args = params.get("name"), params.get("arguments") or {}
        if name not in [t["name"] for t in TOOLS[kind]]:
            return self.message({"id": 3, "error": {"code": -32602, "message": "Unknown tool"}})

        def answer(value, error=False):
            shape = s.get("shape", "page") if kind == "new" and not isinstance(value, str) else "text"
            result = {"content": [{"type": "text", "text": value if isinstance(value, str) else json.dumps(value)}]}
            if error:
                result["isError"] = True
            if shape != "text":
                result["content"][0]["text"] = "Here is what I found: Sample 1"
            if shape == "page":
                result["structuredContent"] = value
            self.message({"id": 3, "result": result})

        total = s.get("count", 3)
        if name == "GetCurrentUser":
            return answer({"user": {"id": "00000000-0000-4000-8000-000000000000", "name": "Sample User"}})
        if name == "list_issues":
            start = int(args.get("cursor", 0))
            end = min(total, start + args.get("limit", 50))
            more = {"hasNextPage": True, "cursor": str(end)} if end < total else {"hasNextPage": False}
            return answer({"issues": [issue(i) for i in range(start + 1, end + 1)], **more})
        if "view" not in args or args.get("limit", 0) > 50 or ("select" in args and s.get("refuseSelect")):
            return answer("Invalid arguments", True)
        start = args.get("skip", 0)
        rows = [issue(i) for i in range(start + 1, min(total, start + args["limit"]) + 1)]
        count = {"totalCount": total} if s.get("shape") == "text" else {}
        answer({"page": {"offset": start, "count": len(rows), "hasMore": start + len(rows) < total}, "issues": rows, **count})


ThreadingHTTPServer(("127.0.0.1", PORT), Handler).serve_forever()
