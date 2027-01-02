import Foundation

/// Claude Code's `get_usage` reply.
public enum ClaudeLimits {
    static func session(_ used: Double, _ reset: Double?) -> AccountWindow { AccountWindow(id: "session", label: "5-hour", kind: .session, used: used, resetsAt: reset, minutes: 300) }
    static func week(_ used: Double, _ reset: Double?) -> AccountWindow { AccountWindow(id: "week", label: "Week", kind: .weekly, used: used, resetsAt: reset, minutes: 10080) }

    /// `{subscription_type, rate_limits_available, rate_limits: {five_hour, seven_day: {utilization, resets_at}, limits: [...]}}`.
    /// A window that is null is not there: it is not one at 0%. Only `rate_limits_available: false` says the account has no
    /// limits; available and none of them there means Claude Code could not get them just then.
    public static func parse(_ usage: [String: Any], account: [String: Any]?, organization: String?, at now: Double) -> Result<AccountReading, LimitFailure> {
        if usage["rate_limits_available"] as? Bool == false { return .failure(.noLimits) }
        guard let rates = usage["rate_limits"] as? [String: Any] else { return .failure(.unreadable) }
        func window(_ key: String) -> (Double, Double?)? {
            guard let entry = rates[key] as? [String: Any], let used = LimitsFile.number(entry["utilization"]) else { return nil }
            return (used, time(entry["resets_at"]))
        }
        var windows = [window("five_hour").map { session($0.0, $0.1) }, window("seven_day").map { week($0.0, $0.1) }].compactMap { $0 }
        windows += models(rates)
        guard !windows.isEmpty else { return .failure(.unreadable) }
        return .success(AccountReading(windows: windows, at: now, plan: usage["subscription_type"] as? String ?? account?["subscriptionType"] as? String,
                                       email: account?["email"] as? String, workspace: Fingerprint.of(organization), triedAt: now))
    }

    /// Each model's own weekly limit: from `limits`, else the older `model_scoped`.
    private static func models(_ rates: [String: Any]) -> [AccountWindow] {
        func model(_ name: String, _ used: Double, _ reset: Any?) -> AccountWindow {
            AccountWindow(id: "model-" + name.lowercased(), label: "\(name) week", kind: .model, used: used, resetsAt: time(reset), minutes: 10080)
        }
        let scoped = (rates["limits"] as? [[String: Any]] ?? []).compactMap { entry -> AccountWindow? in
            guard entry["kind"] as? String == "weekly_scoped", let used = LimitsFile.number(entry["percent"]) ?? LimitsFile.number(entry["utilization"]),
                  let name = ((entry["scope"] as? [String: Any])?["model"] as? [String: Any])?["display_name"] as? String, !name.isEmpty else { return nil }
            return model(name, used, entry["resets_at"])
        }
        let found = !scoped.isEmpty ? scoped : (rates["model_scoped"] as? [[String: Any]] ?? []).compactMap { entry in
            guard let name = entry["display_name"] as? String, !name.isEmpty, let used = LimitsFile.number(entry["utilization"]) else { return nil }
            return model(name, used, entry["resets_at"])
        }
        var seen = Set<String>()
        return found.filter { seen.insert($0.id).inserted }
    }

    /// "2026-10-09T08:20:00.003518+00:00", without the fraction.
    static func time(_ value: Any?) -> Double? { ISODate.seconds(value as? String)?.rounded(.down) }
}

/// The two answers a Codex reading is made of, which come in either order.
public struct CodexAnswers {
    private var account: [String: Any]?, limits: [String: Any]?, isRefused = false

    public init() {}

    /// `result`: nil when Codex refused. Returns nil while the other answer is still needed.
    public mutating func take(_ method: String, _ result: [String: Any]?, at now: Double) -> Result<AccountReading, LimitFailure>? {
        if method == "account/read" {
            guard let result else { return .failure(.unreadable) }
            if let failure = CodexLimits.signIn(result) { return .failure(failure) }
            account = result
        } else {
            limits = result
            isRefused = result == nil
        }
        // A refusal says nothing by itself: without a sign-in Codex refuses too, and often before it says who is signed in.
        guard let account else { return nil }
        // Signed in, and no limits: Codex asks for them over the network.
        if isRefused { return .failure(.offline) }
        return limits.map { CodexLimits.parse(account: account, limits: $0, at: now) }
    }
}

/// Codex's `account/rateLimits/read` reply, and the `rate_limits` of a `token_count` event in its logs.
public enum CodexLimits {
    /// `account` is the `account/read` reply, `limits` the `account/rateLimits/read` one.
    public static func parse(account: [String: Any], limits: [String: Any], at now: Double) -> Result<AccountReading, LimitFailure> {
        if let failure = signIn(account) { return .failure(failure) }
        let who = account["account"] as? [String: Any]
        let byId = limits["rateLimitsByLimitId"] as? [String: Any]
        // Other limits (a model's own) are in the same reply under other names: they are never the account's.
        let main = byId?["codex"] as? [String: Any] ?? (limits["rateLimits"] as? [String: Any]).flatMap { isMain($0["limitId"]) ? $0 : nil }
        guard let main else { return .failure(limits["rateLimits"] == nil && byId == nil ? .unreadable : .noLimits) }
        let plan = main["planType"] as? String ?? who?["planType"] as? String
        var found = windows(main, plan: plan, at: now, keys: .init(used: "usedPercent", minutes: "windowDurationMins", reset: "resetsAt", resetIn: nil))
        if let credit = main["individualLimit"] as? [String: Any], let left = LimitsFile.number(credit["remainingPercent"]) {
            found.append(AccountWindow(id: "credit", label: "Monthly credit limit", kind: .monthly, used: 100 - left, resetsAt: LimitsFile.number(credit["resetsAt"])))
        }
        guard !found.isEmpty else { return .failure(.noLimits) }
        return .success(AccountReading(windows: found, at: now, plan: plan, email: who?["email"] as? String,
                                       workspace: Fingerprint.of((account["workspaceRouting"] as? [String: Any])?["chatgptAccountId"] as? String), triedAt: now))
    }

    /// What `account/read` says about the sign-in; nil: signed in with a plan.
    public static func signIn(_ account: [String: Any]) -> LimitFailure? {
        guard let who = account["account"] as? [String: Any] else { return .signedOut }
        return (who["type"] as? String)?.lowercased() == "apikey" ? .apiKey : nil
    }

    /// A `token_count` event: `payload.rate_limits`, with the event's own time.
    public static func fromLog(_ payload: [String: Any], at time: Double) -> AccountReading? {
        guard let rates = payload["rate_limits"] as? [String: Any], isMain(rates["limit_id"]) else { return nil }
        let plan = rates["plan_type"] as? String
        let found = windows(rates, plan: plan, at: time, keys: .init(used: "used_percent", minutes: "window_minutes", reset: "resets_at", resetIn: "resets_in_seconds"))
        return found.isEmpty ? nil : AccountReading(windows: found, at: time, source: .log, plan: plan)
    }

    private static func isMain(_ id: Any?) -> Bool { (id as? String).map { $0 == "codex" } ?? true }

    private struct Keys { var used: String, minutes: String, reset: String, resetIn: String? }

    /// By each window's length, not by its place: a plan can have only the weekly one, as `primary`.
    private static func windows(_ rates: [String: Any], plan: String?, at time: Double, keys: Keys) -> [AccountWindow] {
        let monthlyPlan = ["free", "go"].contains(plan?.lowercased())
        var found: [AccountWindow] = []
        for (place, usual) in [("primary", monthlyPlan ? 43_200.0 : 300), ("secondary", 10_080)] {
            guard let window = rates[place] as? [String: Any], let used = LimitsFile.number(window[keys.used]) else { continue }
            let said = LimitsFile.number(window[keys.minutes]).flatMap { $0 > 0 ? $0 : nil }
            let (id, label, kind) = name(said ?? usual)
            guard !found.contains(where: { $0.id == id }) else { continue }
            let reset = LimitsFile.number(window[keys.reset]) ?? keys.resetIn.flatMap { LimitsFile.number(window[$0]) }.map { time + $0 }
            found.append(AccountWindow(id: id, label: label, kind: kind, used: used, resetsAt: reset.flatMap { $0 > 0 ? $0 : nil }, minutes: said ?? usual))
        }
        return found
    }

    static func name(_ minutes: Double) -> (id: String, label: String, kind: LimitKind) {
        if minutes >= 28 * 1440 { return ("month", "Month", .monthly) }
        if minutes >= 7 * 1440 { return ("week", "Week", .weekly) }
        if minutes >= 60 { return ("session", "\(Int((minutes / 60).rounded()))-hour", .session) }
        return ("session", "\(Int(minutes))-minute", .session)
    }
}

/// Cursor's `GetCurrentPeriodUsage` reply.
public enum CursorLimits {
    public static func parse(_ data: Data, at now: Double) -> Result<AccountReading, LimitFailure> {
        guard let reply = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return .failure(.unreadable) }
        let plan = reply["planUsage"] as? [String: Any] ?? [:]
        let start = milliseconds(reply["billingCycleStart"]), end = milliseconds(reply["billingCycleEnd"])
        let minutes = start.flatMap { s in end.map { ($0 - s) / 60 } }.flatMap { $0 > 0 ? $0 : nil }
        let found = [("total", "Overall", "totalPercentUsed"), ("auto", "Cursor models", "autoPercentUsed"), ("api", "Other models", "apiPercentUsed")].compactMap { id, label, key in
            LimitsFile.number(plan[key]).map { AccountWindow(id: id, label: label, kind: .monthly, used: $0, resetsAt: end, minutes: minutes) }
        }
        // A team's or a company's plan has no percentages (or the reply has no cycle at all, which is no answer we know).
        guard !found.isEmpty else { return .failure(end == nil && reply["planUsage"] == nil ? .unreadable : .noPercent) }
        return .success(AccountReading(windows: found, at: now, triedAt: now))
    }

    /// Milliseconds as a number or as text, in seconds.
    static func milliseconds(_ value: Any?) -> Double? {
        (LimitsFile.number(value) ?? (value as? String).flatMap(Double.init)).flatMap { $0 > 0 ? $0 / 1000 : nil }
    }

    /// The short-lived token the API key is exchanged for.
    public static func token(_ data: Data) -> String? {
        (((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["accessToken"] as? String).flatMap { $0.isEmpty ? nil : $0 }
    }
}

/// Whether Codex will run the app's hooks: it runs only those the user has approved.
public enum CodexTrust: Equatable, Sendable {
    case connected
    /// Codex knows the hooks and waits for the user's yes: `waiting` of `all`.
    case waiting(Int, of: Int)
    /// Codex lists none of ours.
    case notConnected
    case couldNotAsk

    /// The `hooks/list` reply. Only the hooks that run `ai-notch-hook codex` are ours.
    public static func parse(_ reply: [String: Any]) -> CodexTrust {
        guard let data = reply["data"] as? [[String: Any]] else { return .couldNotAsk }
        var ours: [String: Bool] = [:]
        for hook in data.flatMap({ $0["hooks"] as? [[String: Any]] ?? [] }) {
            guard let command = hook["command"] as? String, isOurs(command) else { continue }
            let trusted = hook["enabled"] as? Bool != false && ["trusted", "managed"].contains(hook["trustStatus"] as? String)
            // One hook can be listed for more than one folder.
            let key = hook["key"] as? String ?? "\(hook["eventName"] as? String ?? "")|\(hook["matcher"] as? String ?? "")|\(command)"
            ours[key] = (ours[key] ?? true) && trusted
        }
        guard !ours.isEmpty else { return .notConnected }
        let waiting = ours.values.filter { !$0 }.count
        return waiting == 0 ? .connected : .waiting(waiting, of: ours.count)
    }

    /// `'/…/ai-notch-hook' codex`, quoted or not.
    static func isOurs(_ command: String) -> Bool {
        let words = command.split(whereSeparator: \.isWhitespace)
        guard words.last == "codex", words.count > 1 else { return false }
        return words[words.count - 2].trimmingCharacters(in: CharacterSet(charactersIn: "'\"")).hasSuffix("/ai-notch-hook")
    }
}
