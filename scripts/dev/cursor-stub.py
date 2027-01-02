#!/usr/bin/env python3
"""A stand-in for Cursor's usage API, on 127.0.0.1 only.

    python3 cursor-stub.py <state.json> <port> <requests.log>

    POST /auth/exchange_user_api_key                                  the made-up key for a short-lived token
    POST /aiserver.v1.DashboardService/GetCurrentPeriodUsage          the plan's percentages
    POST /aiserver.v1.DashboardService/GetFilteredUsageEvents         the requests between two times, newest first

The state file is read on every request:
    "key": "made-up"                        the key it accepts
    "plan": "pro" | "team" | "changed"      percentages, a plan without any, a reply of another shape
    "exchange": "ok" | "redirect" | "error" a 302 to /stolen, or a 500
    "usage": "ok" | "redirect" | "error" | "slow" | "refused"   "refused": a 401 whatever the token
    "forget": 1                             changed: every token given so far is no longer good
    "used": [41.2, 72.9, 12]                overall, Cursor models, other models
    "events": "<file>"                      a JSON list of the requests, as the dashboard's rows
    "listing": "ok" | "closed" | "limit" | "error" | "redirect" | "changed" | "ignores"   a 403, a 429, a 500, a 302 to /stolen,
                                            a reply of another shape, always the first page
    "others": {"<key>": "<file>"}           other accounts: their keys, and each one's own requests
    "script": [["ok", "error"], "<name>"]   how the next listings are answered, one after the other, then as "listing" says; a new
                                            name starts a new one. Besides those: "drop" (the line is cut), "empty" (an empty
                                            object), "short" (a request is missing), "again" (the page before), "hang"
    "empty_at": 2, "short_at": 2            that page is an empty object, or lacks its last request,
    "after": <ms>                           in listings that begin later than this
    "less": 6, "most": 100                  the count is that many too low, or never above this
    "past": "empty"                         a page after the last one is an empty object, not a count without requests
    "wait": 0.5                             seconds before each listing is answered
    "retry": 1                              the seconds a 429 asks for

The log has one line per request: its time, path, whether the key or a token came, and the headers that matter. No key or token.
"""
import json
import secrets
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

STATE, PORT, LOG = sys.argv[1], int(sys.argv[2]), sys.argv[3]
tokens, scripts, lock = {}, {}, threading.Lock()


def state():
    with open(STATE) as f:
        return json.load(f)


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def reply(self, status, body=None, headers=None):
        data = json.dumps(body or {}).encode()
        self.send_response(status)
        for k, v in (headers or {}).items():
            self.send_header(k, v)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        try:
            self.wfile.write(data)
        except (BrokenPipeError, ConnectionResetError):
            pass  # The app was killed while it asked.

    def do_GET(self):
        self.handle_one("GET")

    def do_POST(self):
        self.handle_one("POST")

    def handle_one(self, method):
        s = state()
        body = self.rfile.read(int(self.headers.get("Content-Length") or 0)).decode()
        bearer = (self.headers.get("Authorization") or "").removeprefix("Bearer ")
        keys = {s["key"]: s.get("events"), **s.get("others", {})}
        owner, turn = tokens.get(bearer, (None, None))
        good = owner in keys and turn == s.get("forget", 0)
        with open(LOG, "a") as f:
            f.write(json.dumps({"at": time.time(), "method": method, "path": self.path, "body": body, "bearer": "key" if bearer in keys else "token" if bearer in tokens else "other" if bearer else "none",
                                "connect": self.headers.get("connect-protocol-version"), "client": self.headers.get("x-cursor-client-type"), "cookie": self.headers.get("Cookie") is not None}) + "\n")
        stolen = {"Location": f"http://127.0.0.1:{PORT}/stolen"}
        if self.path == "/auth/exchange_user_api_key":
            if s.get("exchange") == "redirect":
                return self.reply(302, headers=stolen)
            if s.get("exchange") == "error":
                return self.reply(500)
            if bearer not in keys:
                return self.reply(401, {"error": "invalid key"})
            token = secrets.token_hex(16)
            tokens[token] = (bearer, s.get("forget", 0))
            return self.reply(200, {"accessToken": token, "refreshToken": secrets.token_hex(16)})
        if self.path == "/aiserver.v1.DashboardService/GetCurrentPeriodUsage":
            how = s.get("usage", "ok")
            if how == "slow":
                time.sleep(30)
            if how == "redirect":
                return self.reply(302, headers=stolen)
            if how == "error":
                return self.reply(500)
            if how == "refused" or not good:
                return self.reply(401, {"code": "unauthenticated"})
            if s.get("plan") == "changed":
                return self.reply(200, {"somethingNew": 1})
            now = time.time()
            out = {"billingCycleStart": str(int((now - 11 * 86400) * 1000)), "billingCycleEnd": str(int((now + 19 * 86400) * 1000))}
            if s.get("plan", "pro") == "pro":
                total, auto, api = s.get("used", [41.2, 72.9, 12])
                out["planUsage"] = {"totalPercentUsed": total, "autoPercentUsed": auto, "apiPercentUsed": api}
            return self.reply(200, out)
        if self.path == "/aiserver.v1.DashboardService/GetFilteredUsageEvents":
            how = s.get("listing", "ok")
            if not good:
                return self.reply(401, {"code": "unauthenticated"})
            asked = json.loads(body)
            late = int(asked["startDate"]) > s.get("after", 0)
            if "script" in s:
                answers, name = s["script"]
                with lock:
                    count = scripts[name] = scripts.get(name, 0) + 1
                how = answers[count - 1] if count <= len(answers) else how
            time.sleep(30 if how == "hang" else s.get("wait", 0))
            if how == "drop":
                return
            if how in ("closed", "error"):
                return self.reply(403 if how == "closed" else 500, {"code": "no"})
            if how == "limit":
                return self.reply(429, headers={"Retry-After": str(s.get("retry", 5))})
            if how == "redirect":
                return self.reply(302, headers=stolen)
            if how == "changed":
                return self.reply(200, {"somethingNew": 1})
            with open(keys[owner]) as f:
                rows = [r for r in json.load(f) if int(asked["startDate"]) <= int(r["timestamp"]) <= int(asked["endDate"])]
            rows.sort(key=lambda r: -int(r["timestamp"]))
            size, page = asked["pageSize"], 1 if how == "ignores" else max(asked["page"] - (how == "again"), 1)
            if not rows or how == "empty" or late and s.get("empty_at") == page or s.get("past") == "empty" and (page - 1) * size >= len(rows):
                return self.reply(200, {})
            shown = rows[(page - 1) * size:page * size]
            total = max(min(len(rows) - s.get("less", 0), s.get("most", len(rows))), 0)
            return self.reply(200, {"totalUsageEventsCount": total, "usageEventsDisplay": shown[:-1] if how == "short" or late and s.get("short_at") == page else shown})
        self.reply(404)


ThreadingHTTPServer(("127.0.0.1", PORT), Handler).serve_forever()
