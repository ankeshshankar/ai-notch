import Foundation
import VPNCore
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// Turns the split-tunnel hostnames into IPv4 addresses at connect time: the A records of the
/// name, and, for a MongoDB cluster name, the A records of every shard host in its
/// `_mongodb._tcp` SRV record. Atlas shard addresses change, so nothing here is kept.
enum Resolver {
    /// Every name resolved at once; a name that does not answer in time is left out.
    static func resolveAll(_ names: [String]) -> [String: [String]] {
        let lock = NSLock()
        var out: [String: [String]] = [:]
        let work = names.filter { SplitTunnel.isValid($0) && SplitTunnel.ipv4($0) == nil && SplitTunnel.network($0) == nil }
        DispatchQueue.concurrentPerform(iterations: work.count) { i in
            let found = addresses(of: work[i])
            lock.lock(); out[work[i]] = found; lock.unlock()
        }
        return out
    }

    static func addresses(of name: String) -> [String] {
        var out = ipv4(of: name)
        for shard in srvTargets(of: name) { out += ipv4(of: shard) }
        return Array(Set(out)).sorted()
    }

    private static func ipv4(of name: String) -> [String] {
        var hints = addrinfo()
        hints.ai_family = AF_INET
        hints.ai_socktype = SOCK_STREAM
        var result: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(name, nil, &hints, &result) == 0, let first = result else { return [] }
        defer { freeaddrinfo(result) }
        var out: [String] = []
        var node: UnsafeMutablePointer<addrinfo>? = first
        while let current = node {
            if let sa = current.pointee.ai_addr, current.pointee.ai_family == AF_INET {
                var addr = sa.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
                var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                if inet_ntop(AF_INET, &addr, &buffer, socklen_t(INET_ADDRSTRLEN)) != nil {
                    out.append(String(cString: buffer))
                }
            }
            node = current.pointee.ai_next
        }
        return out
    }

    /// The hosts in `_mongodb._tcp.<name>`, asked of the system resolver's servers through dig.
    private static func srvTargets(of name: String) -> [String] {
        let dig = Process()
        dig.executableURL = URL(fileURLWithPath: "/usr/bin/dig")
        dig.arguments = ["+short", "+time=2", "+tries=1", "SRV", "_mongodb._tcp." + name]
        let pipe = Pipe()
        dig.standardOutput = pipe
        dig.standardError = FileHandle.nullDevice
        dig.standardInput = FileHandle.nullDevice
        dig.environment = ["PATH": "/usr/bin:/bin"]
        do { try dig.run() } catch { return [] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        dig.waitUntilExit()
        return String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline).compactMap { line in
            // "priority weight port target."
            let parts = line.split(separator: " ")
            guard parts.count == 4 else { return nil }
            let target = String(parts[3]).trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased()
            return SplitTunnel.isValid(target) ? target : nil
        }
    }
}
