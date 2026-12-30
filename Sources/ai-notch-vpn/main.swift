import Foundation
import VPNCore

// ai-notch-vpn up | down | status | auto on|off [minutes] | hook
//
// `hook` is Claude Code's PreToolUse hook (Bash): when the command needs a host on the split list
// (vpn-split-hosts.txt) it brings the VPN up and waits for it, then lets the command run. It never
// blocks a command, never prints one, and always exits 0. Everything else talks to the helper.

func send(_ request: VPNRequest, timeout: Int = 8) -> VPNReply? {
    guard let data = try? UnixSocket.exchange(VPNPaths.controlSocket, VPNWire.encode(request), timeout: timeout),
          let reply = VPNWire.decode(VPNReply.self, data) else { return nil }
    return reply
}

func hosts() -> [String] {
    let text = (try? String(contentsOfFile: SplitTunnel.hostsFile, encoding: .utf8)) ?? ""
    return SplitTunnel.parse(text)
}

func describe(_ status: VPNStatus?) -> String {
    guard let status else { return "helper not running" }
    var line = status.session.map { $0.phase.label } ?? "off"
    if let auto = status.auto {
        line += auto.enabled ? ", auto on (idle \(auto.idleMinutes) min)" : ", auto off"
        if let left = auto.idleSecondsLeft { line += ", disconnects in \(left / 60)m\(left % 60)s" }
        if auto.manual { line += ", manual" }
    }
    return line
}

/// Waits up to `seconds` for the VPN to come up. nil when it did, else the reason it did not.
func waitUp(seconds: Double) -> String? {
    let deadline = Date().addingTimeInterval(seconds)
    var promptSince: Date?
    while Date() < deadline {
        guard let status = send(VPNRequest(.status))?.status else { return "the VPN helper is not running" }
        if let session = status.session {
            if session.phase == .connected { return nil }
            if session.prompt != nil {
                promptSince = promptSince ?? Date()
                // The notch answers a saved password within a few seconds; after that it needs you.
                if Date().timeIntervalSince(promptSince!) > 10 { return "the VPN needs a sign-in: open AI Notch and sign in" }
            } else {
                promptSince = nil
            }
        } else if let end = status.lastEnd, !end.byUser, let reason = end.reason {
            return "the VPN did not connect: \(reason)"
        }
        Thread.sleep(forTimeInterval: 0.5)
    }
    return "the VPN did not come up in \(Int(seconds)) s"
}

func warn(_ text: String) {
    let out: [String: Any] = ["hookSpecificOutput": ["hookEventName": "PreToolUse",
                                                     "additionalContext": "AI Notch VPN: \(text). The command runs anyway."]]
    if let data = try? JSONSerialization.data(withJSONObject: out) { FileHandle.standardOutput.write(data + Data("\n".utf8)) }
}

func hook() {
    let input = FileHandle.standardInput.readDataToEndOfFile()
    guard let object = try? JSONSerialization.jsonObject(with: input) as? [String: Any],
          object["tool_name"] as? String == "Bash",
          let command = (object["tool_input"] as? [String: Any])?["command"] as? String else { return }
    // With nothing listed there is no host a command could need, so the VPN is left alone.
    let list = hosts()
    guard !list.isEmpty else { return }
    guard let reason = AutoMatch.reason(command: command, hosts: list, cwd: object["cwd"] as? String) else { return }
    guard let reply = send(VPNRequest(.lease, name: reason, splitHosts: list)), reply.ok else {
        warn("the helper is not running, so the VPN was not started")
        return
    }
    guard let status = reply.status, status.auto?.enabled == true else { return }
    if status.session?.phase == .connected { return }
    if let why = waitUp(seconds: 20) { warn(why) }
}

let args = CommandLine.arguments
switch args.count > 1 ? args[1] : "" {
case "hook":
    hook()
    exit(0)
case "up":
    guard let reply = send(VPNRequest(.lease, name: "cli", splitHosts: hosts())), reply.ok else { print("helper not running"); exit(1) }
    if reply.status?.auto?.enabled != true { print("auto mode is off: turn it on with `ai-notch-vpn auto on` or connect in the notch"); exit(1) }
    if let why = waitUp(seconds: 30) { print(why); exit(1) }
    print("up")
case "down":
    guard let reply = send(VPNRequest(.disconnect)), reply.ok else { print("helper not running"); exit(1) }
    print("down")
case "status":
    print(describe(send(VPNRequest(.status))?.status))
case "auto":
    guard args.count > 2, ["on", "off"].contains(args[2]) else { print("usage: ai-notch-vpn auto on|off [minutes]"); exit(2) }
    let minutes = args.count > 3 ? Int(args[3]) : nil
    guard let reply = send(VPNRequest(.auto, auto: args[2] == "on", idleMinutes: minutes)), reply.ok else { print("helper not running"); exit(1) }
    print(describe(reply.status))
default:
    print("usage: ai-notch-vpn up | down | status | auto on|off [minutes] | hook")
    exit(2)
}
