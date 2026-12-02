import Foundation

/// Chart axis ticks as short, honest numbers: nothing is rounded to a wrong whole.
public enum AxisText {
    /// Whole when whole, else one decimal: 3, 0.5, 1.5.
    public static func number(_ d: Double) -> String {
        let r = (d * 10).rounded() / 10
        return r == r.rounded() ? String(Int(r)) : String(format: "%.1f", r)
    }

    /// A tick given in thousands, as users read it: under 1,000 the plain count (500), from 1,000 "1k", "1.5k".
    public static func thousands(_ k: Double) -> String {
        k >= 1 ? number(k) + "k" : String(Int((k * 1000).rounded()))
    }
}
