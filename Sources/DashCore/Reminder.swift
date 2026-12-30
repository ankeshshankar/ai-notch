import Foundation

/// "Remind me" about a pull request or an agent. It tells only the user, and lives only on this Mac.
public struct Reminder: Codable, Equatable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable { case pullRequest, agent }
    public var kind: Kind
    /// The pull request's id ("workspace/repository#7") or the chat's.
    public var key: String
    public var name: String
    public var url: URL?
    public var setAt: Double
    /// When it comes back.
    public var at: Double
    /// When it did come back; nil until then.
    public var cameAt: Double?

    public init(kind: Kind, key: String, name: String, url: URL? = nil, setAt: Double = 0, at: Double = 0, cameAt: Double? = nil) {
        self.kind = kind; self.key = key; self.name = name; self.url = url; self.setAt = setAt; self.at = at; self.cameAt = cameAt
    }

    /// One reminder for each thing.
    public var id: String { "\(kind.rawValue):\(key)" }
    public var isDue: Bool { cameAt != nil }
    /// It came later than asked: the Mac slept, or the app was not running.
    public var isLate: Bool { cameAt.map { $0 - at > 120 } ?? false }
}

/// The times to choose from.
public enum ReminderChoice: String, CaseIterable, Sendable {
    case halfHour, twoHours, tomorrow

    public var title: String {
        switch self {
        case .halfHour: "In 30 min"
        case .twoHours: "In 2 h"
        case .tomorrow: "Tomorrow morning"
        }
    }

    /// Tomorrow is the next day on the calendar, at 9 in the morning by the clock.
    public func time(from now: Double, calendar: Calendar = .current) -> Double {
        switch self {
        case .halfHour: return now + 1800
        case .twoHours: return now + 7200
        case .tomorrow:
            let date = Date(timeIntervalSince1970: now)
            guard let next = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: date)), let nine = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: next) else { return now + 86_400 }
            return nine.timeIntervalSince1970
        }
    }
}

/// All reminders, and which come back when. Pure: the time comes in, those to tell of come out, each once.
public struct ReminderList: Codable, Equatable, Sendable {
    public private(set) var all: [Reminder] = []
    public init(_ all: [Reminder] = []) { self.all = all }

    public subscript(id: String) -> Reminder? { all.first { $0.id == id } }

    /// Those whose time is up, the oldest first.
    public var due: [Reminder] { all.filter(\.isDue).sorted { ($0.at, $0.id) < ($1.at, $1.id) } }
    /// When the next one comes back.
    public var next: Double? { all.filter { !$0.isDue }.map(\.at).min() }

    /// Takes the place of an earlier one about the same thing.
    public mutating func set(_ thing: Reminder, _ choice: ReminderChoice, now: Double, calendar: Calendar = .current) {
        var r = thing
        r.setAt = now; r.at = choice.time(from: now, calendar: calendar); r.cameAt = nil
        remove(r.id)
        all.append(r)
    }

    public mutating func remove(_ id: String) { all.removeAll { $0.id == id } }

    /// The ones whose time has just come. `held`: those not to tell of yet, while their pull request is looked up.
    public mutating func step(now: Double, held: Set<String> = []) -> [Reminder] {
        guard let next, next <= now else { return [] }
        var came = [Reminder]()
        for i in all.indices where !all[i].isDue && all[i].at <= now && !held.contains(all[i].id) {
            all[i].cameAt = now
            came.append(all[i])
        }
        return came.sorted { ($0.at, $0.id) < ($1.at, $1.id) }
    }
}

/// The words of a reminder's time. `clock` writes a time of day the way the page does.
public enum ReminderWords {
    /// On its row: "5:40 PM", "Tomorrow, 9:00 AM", then "Now", or "From 9:00 AM" when it came late.
    public static func pill(_ r: Reminder, now: Double, calendar: Calendar = .current, clock: (Double) -> String) -> String {
        guard r.isDue else { return day(r.at, now, calendar).map { "\($0), \(clock(r.at))" } ?? clock(r.at) }
        guard r.isLate else { return "Now" }
        return "From " + (day(r.at, now, calendar).map(inside) ?? clock(r.at))
    }

    /// On a card: "from 3:40 PM", "from yesterday, 5:40 PM".
    public static func since(_ r: Reminder, now: Double, calendar: Calendar = .current, clock: (Double) -> String) -> String {
        "from " + (day(r.at, now, calendar).map { "\(inside($0)), \(clock(r.at))" } ?? clock(r.at))
    }

    /// "Yesterday" inside a sentence; a date stays as it is.
    private static func inside(_ day: String) -> String { day == "Yesterday" || day == "Tomorrow" ? day.lowercased() : day }

    /// The day, unless it is today.
    static func day(_ t: Double, _ now: Double, _ calendar: Calendar) -> String? {
        let a = calendar.startOfDay(for: Date(timeIntervalSince1970: now)), b = calendar.startOfDay(for: Date(timeIntervalSince1970: t))
        switch calendar.dateComponents([.day], from: a, to: b).day ?? 0 {
        case 0: return nil
        case 1: return "Tomorrow"
        case -1: return "Yesterday"
        default:
            var style = Date.FormatStyle.dateTime.day().month(.abbreviated)
            style.calendar = calendar; style.timeZone = calendar.timeZone
            return Date(timeIntervalSince1970: t).formatted(style)
        }
    }
}
