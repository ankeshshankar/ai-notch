import Foundation

/// Which transcript counts a Claude reply. A forked subagent or chat starts its file with a copy of the replies it
/// continues from, so one request can be in several files; it counts in one. Replies are kept as short hashes of
/// message id and request id, 6 bytes each, in `Data` (8 characters each in the ledger).
public struct ReplyIndex: Sendable {
    /// 48 bits: with a million replies, the chance that any two meet is about 1 in 500.
    public typealias Key = UInt64
    static let width = 6

    /// FNV-1a, folded to 48 bits. Written to the ledger, so it must stay the same.
    public static func key(message: String, request: String?) -> Key {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        func mix(_ byte: UInt8) { hash = (hash ^ UInt64(byte)) &* 0x100_0000_01b3 }
        message.utf8.forEach(mix)
        mix(0)
        request?.utf8.forEach(mix)
        return (hash >> 48) ^ (hash & 0xffff_ffff_ffff)
    }

    public static func append(_ key: Key, to data: inout Data) {
        for shift in stride(from: 0, to: width * 8, by: 8) { data.append(UInt8(truncatingIfNeeded: key >> UInt64(shift))) }
    }

    public static func append(_ key: Key, to data: inout Data?) { var kept = data ?? Data(); data = nil; append(key, to: &kept); data = kept }

    public static func keys(_ data: Data) -> [Key] {
        data.withUnsafeBytes { bytes in
            (0..<bytes.count / width).map { i in (0..<width).reduce(Key(0)) { $0 | Key(bytes[i * width + $1]) << Key($1 * 8) } }
        }
    }

    /// Who comes first when two files hold a reply: the file that began earlier, a chat before a subagent, then the
    /// file made earlier (forks of one subagent begin with the same line). Never the order files are read in.
    public struct Rank: Comparable, Sendable {
        var began: Double, isAgent: Bool, made: Double, path: String
        public init(began: Double, isAgent: Bool, made: Double, path: String) { self.began = began; self.isAgent = isAgent; self.made = made; self.path = path }
        public static func < (a: Rank, b: Rank) -> Bool {
            (a.began, a.isAgent ? 1 : 0, a.made, a.path) < (b.began, b.isAgent ? 1 : 0, b.made, b.path)
        }
    }

    public enum Owner: Equatable, Sendable {
        case file(String)
        /// Its file is gone; the archive holds its count.
        case archive
    }

    /// Paths are numbered, so a reply takes 12 bytes here. 0 is the archive.
    private var owners: [Key: UInt32] = [:]
    private var paths: [String] = [""]
    private var numbers: [String: UInt32] = [:]

    public init() {}
    public var count: Int { owners.count }
    public mutating func reserve(_ n: Int) { owners.reserveCapacity(n) }

    public func owner(of key: Key) -> Owner? { owners[key].map { $0 == 0 ? .archive : .file(paths[Int($0)]) } }

    public mutating func set(_ key: Key, _ owner: Owner) {
        guard case .file(let path) = owner else { owners[key] = 0; return }
        if let known = numbers[path] { owners[key] = known; return }
        let next = UInt32(paths.count)
        paths.append(path)
        numbers[path] = next
        owners[key] = next
    }

    /// The file is read again from its start (nil: the archive forgets): what it counted is free.
    public mutating func release(_ keys: [Key], of path: String?) {
        guard let number = path.map({ numbers[$0] }) ?? 0 else { return }
        for key in keys where owners[key] == number { owners[key] = nil }
    }
}
