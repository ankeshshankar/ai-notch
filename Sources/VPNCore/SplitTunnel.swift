import Foundation

/// Split tunnel: only the hosts the user lists go through the VPN; the default route stays on the
/// normal interface. With an empty list there is no split: the server's routes hold. The app reads the list from a file the user can edit and sends it with
/// Connect; the root helper never reads that file, so every entry is checked again here, and
/// only a hostname, an IPv4 address or an IPv4 network (CIDR) gets through.
public enum SplitTunnel {
    /// The user's list, one entry per line (`#` starts a comment).
    public static var hostsFile: String {
        NSHomeDirectory() + "/Library/Application Support/AINotch/vpn-split-hosts.txt"
    }

    /// Written the first time: how the list works, with no entries. An empty list means a full
    /// tunnel: the server's own routes decide what goes through the VPN.
    public static let seedText = """
        # Hosts that go through the VPN. Everything else uses your normal network.
        # One per line: a hostname, an IPv4 address or a network like 10.20.0.0/16.
        # A MongoDB Atlas cluster name is expanded to its shard hosts when you connect.
        # With no entries here, the VPN server decides what goes through it.

        """

    /// Whether a connection sends everything the server routes: asked for, or nothing is listed.
    public static func isFull(hosts: [String]?, asked: Bool?) -> Bool {
        asked == true || (hosts ?? []).isEmpty
    }

    public static let maxEntries = 64

    /// The valid entries of a list's text, without comments, blanks, repeats or anything odd.
    public static func parse(_ text: String) -> [String] {
        var seen = Set<String>(), out: [String] = []
        for raw in text.split(whereSeparator: \.isNewline) {
            var line = String(raw)
            if let hash = line.firstIndex(of: "#") { line = String(line[..<hash]) }
            line = line.trimmingCharacters(in: .whitespaces).lowercased()
            guard isValid(line), seen.insert(line).inserted else { continue }
            out.append(line)
            if out.count == maxEntries { break }
        }
        return out
    }

    /// A hostname (letters, digits, dots, dashes), an IPv4 address or an IPv4 CIDR.
    public static func isValid(_ entry: String) -> Bool {
        guard !entry.isEmpty, entry.count <= 253 else { return false }
        if let (_, bits) = network(entry) { return bits >= 8 }
        if ipv4(entry) != nil { return true }
        let labels = entry.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2, entry.first != ".", entry.last != "." else { return false }
        return labels.allSatisfy { label in
            !label.isEmpty && label.count <= 63 && label.first != "-" && label.last != "-"
                && label.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
        } && !labels.allSatisfy({ $0.allSatisfy(\.isNumber) })
    }

    public static func ipv4(_ text: String) -> [UInt8]? {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        var out: [UInt8] = []
        for part in parts {
            guard part.allSatisfy(\.isNumber), let v = UInt8(part), part.count <= 3 else { return nil }
            out.append(v)
        }
        return out
    }

    /// "a.b.c.d/n" as its address and prefix length.
    public static func network(_ text: String) -> (String, Int)? {
        let parts = text.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, ipv4(String(parts[0])) != nil, let bits = Int(parts[1]), (0...32).contains(bits) else { return nil }
        return (String(parts[0]), bits)
    }

    public static func mask(bits: Int) -> String {
        let m: UInt32 = bits == 0 ? 0 : UInt32.max << UInt32(32 - bits)
        return "\(m >> 24).\((m >> 16) & 255).\((m >> 8) & 255).\(m & 255)"
    }

    /// OpenVPN's `--route` arguments for the entries, given what each hostname resolves to
    /// (`resolve`) and which networks were already added. Addresses become /32 host routes.
    public static func routes(for entries: [String], resolve: (String) -> [String]) -> [[String]] {
        var seen = Set<String>(), out: [[String]] = []
        func add(_ net: String, _ mask: String) {
            guard seen.insert("\(net)/\(mask)").inserted else { return }
            out.append(["--route", net, mask, "vpn_gateway"])
        }
        for entry in entries {
            if let (net, bits) = network(entry) {
                add(net, mask(bits: bits))
            } else if ipv4(entry) != nil {
                add(entry, "255.255.255.255")
            } else {
                for address in resolve(entry) where ipv4(address) != nil { add(address, "255.255.255.255") }
            }
        }
        return out
    }

    /// The options that keep the default route and the system DNS where they were: the server's
    /// `redirect-gateway`, its public DNS and WINS are ignored; its other routes are kept.
    public static let pullFilters = ["--pull-filter", "ignore", "redirect-gateway",
                                     "--pull-filter", "ignore", "dhcp-option DNS",
                                     "--pull-filter", "ignore", "dhcp-option WINS"]
}
