import Foundation

/// How AI Notch writes a time of day, everywhere: 12-hour with AM or PM, whatever the Mac's own setting is.
public enum ClockTime {
    /// "2:40 PM". The space does not break, so AM or PM never starts a line.
    public static func at(_ t: Double, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.hour, .minute], from: Date(timeIntervalSince1970: t))
        return String(format: "%d:%02d", twelve(c.hour ?? 0), c.minute ?? 0) + "\u{00A0}" + half(c.hour ?? 0)
    }

    /// "2 PM": a chart's hour (0 to 24).
    public static func hour(_ h: Int) -> String { "\(twelve(h))\u{00A0}\(half(h))" }

    /// "2:40 PM" today, "Tue 2:40 PM" on another day of the same week, "3 Jan, 2:40 PM" further away.
    public static func day(_ t: Double, now: Double, calendar: Calendar = .current) -> String {
        let d = Date(timeIntervalSince1970: t), clock = at(t, calendar: calendar)
        if calendar.isDate(d, inSameDayAs: Date(timeIntervalSince1970: now)) { return clock }
        let f = DateFormatter()
        f.calendar = calendar; f.timeZone = calendar.timeZone; f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = abs(t - now) < 7 * 86_400 ? "EEE" : "d MMM,"
        return f.string(from: d) + "\u{00A0}" + clock
    }

    /// "9:05 to 9:40 AM", "11:50 AM to 12:10 PM", "9:05 AM to now".
    public static func span(_ from: Double, _ to: Double?, calendar: Calendar = .current) -> String {
        guard let to else { return at(from, calendar: calendar) + " to now" }
        let a = at(from, calendar: calendar), b = at(to, calendar: calendar)
        return (a.suffix(2) == b.suffix(2) ? String(a.dropLast(3)) : a) + " to " + b
    }

    private static func twelve(_ h: Int) -> Int { h % 12 == 0 ? 12 : h % 12 }
    private static func half(_ h: Int) -> String { h % 24 < 12 ? "AM" : "PM" }
}
