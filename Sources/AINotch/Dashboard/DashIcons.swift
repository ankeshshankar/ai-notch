import SwiftUI

/// The dashboard's own line pictures, drawn on an 18 by 18 field. A path is written as in an SVG file (M L H V C A Z, large
/// and small letters); circles are given apart.
enum DashIcon: Equatable {
    case today, agents, pullRequests, releases, production, issues, usage, tasks, code, machine, search, pin, setup, close, trouble, clock

    fileprivate var paths: [String] {
        switch self {
        case .today: ["M2.5 8 9 2.5 15.5 8v7.5h-13z", "M7 15.5v-4.5h4v4.5"]
        case .agents: ["M1.5 15.5c0-3 2-4.5 5-4.5s5 1.5 5 4.5M11.5 4a3 3 0 0 1 0 5.5M13.5 11.5c2 .5 3 2 3 4"]
        case .pullRequests: ["M4.5 6v6M13.5 12V8c0-2-1-3.5-3.5-3.5H8.5"]
        case .releases: ["M2 11h14l-2.5 4.5h-9zM9 11V2.5l4.5 5.5H9"]
        case .production: ["M7 16 7.7 7h2.6L11 16zM7.5 7V4h3v3M9 1.5V4M12.5 5.5l4-1.5M5.5 5.5l-4-1.5"]
        case .issues: ["M9 5.5v4.2M9 12.2v.3"]
        case .usage: ["M3.5 6.5a2 2 0 0 1 2-2h7a2 2 0 0 1 2 2v7a2 2 0 0 1-2 2h-7a2 2 0 0 1-2-2z", "M4 11h10M7 4.5v-2h4v2"]
        case .tasks: ["M8 15h8M8 5.3v.1M5.2 10.1v.1M10.8 10.1v.1"]
        case .code: ["M5.5 5 1.8 9l3.7 4M12.5 5l3.7 4-3.7 4M10.4 3.5 7.6 14.5"]
        case .machine: ["M3.5 11.5v-6a1.5 1.5 0 0 1 1.5-1.5h8a1.5 1.5 0 0 1 1.5 1.5v6M1.5 14.5h15"]
        case .search: ["M11.4 11.4 15.2 15.2"]
        case .pin: ["M6 2.5h6M7 2.5v4L4.5 10h9L11 6.5v-4", "M9 10v5.5"]
        case .setup: ["M9 1.7v2M9 14.3v2M1.7 9h2M14.3 9h2M3.8 3.8l1.5 1.5M12.7 12.7l1.5 1.5M3.8 14.2l1.5-1.5M12.7 5.3l1.5-1.5"]
        case .close: ["M4 4 14 14M14 4 4 14"]
        case .trouble: ["M9 2.5 16 15H2zM9 7v3.6M9 12.8v.1"]
        case .clock: ["M9 5.5v3.7l2.3 1.5"]
        }
    }
    /// What is filled when the picture is on.
    fileprivate var body: String? { self == .pin ? "M7 2.5h4v4L13.5 10h-9L7 6.5z" : nil }
    /// Middle x, y and radius.
    fileprivate var circles: [(CGFloat, CGFloat, CGFloat)] {
        switch self {
        case .agents: [(6.5, 6.5, 3)]
        case .pullRequests: [(4.5, 4, 2), (4.5, 14, 2), (13.5, 14, 2)]
        case .issues: [(9, 9, 6.5)]
        case .tasks: [(8, 8.5, 6.5)]
        case .search: [(7.8, 7.8, 4.7)]
        case .setup: [(9, 9, 5.1), (9, 9, 1.7)]
        case .clock: [(9, 9, 6.5)]
        default: []
        }
    }
}

struct DashIconView: View {
    let icon: DashIcon
    var size: CGFloat = 18
    var weight: CGFloat = 1.5
    var fills = false
    var body: some View {
        DashIconShape(icon: icon).stroke(style: StrokeStyle(lineWidth: weight * size / 18, lineCap: .round, lineJoin: .round))
            .background { if fills { DashIconShape(icon: icon, isBody: true).fill() } }
            .frame(width: size, height: size).accessibilityHidden(true)
    }
}

private struct DashIconShape: Shape {
    let icon: DashIcon
    var isBody = false
    func path(in rect: CGRect) -> Path {
        var p = Path()
        if isBody {
            if let text = icon.body { SVGPath.add(text, to: &p) }
            return p.applying(CGAffineTransform(scaleX: rect.width / 18, y: rect.height / 18))
        }
        for text in icon.paths { SVGPath.add(text, to: &p) }
        for c in icon.circles { p.addEllipse(in: CGRect(x: c.0 - c.2, y: c.1 - c.2, width: 2 * c.2, height: 2 * c.2)) }
        return p.applying(CGAffineTransform(scaleX: rect.width / 18, y: rect.height / 18))
    }
}

/// As much of an SVG path as the pictures above use.
private enum SVGPath {
    private enum Token { case letter(Character), number(CGFloat) }

    private static func read(_ text: String) -> [Token] {
        var out = [Token](), word = ""
        func flush() { if let n = Double(word) { out.append(.number(n)) }; word = "" }
        for c in text {
            if c.isLetter { flush(); out.append(.letter(c)) }
            else if c == " " || c == "," { flush() }
            else if c == "-" { flush(); word = "-" }
            else if c == ".", word.contains(".") { flush(); word = "." }
            else { word.append(c) }
        }
        flush()
        return out
    }

    static func add(_ text: String, to p: inout Path) {
        let all = read(text)
        var i = 0, at = CGPoint.zero, start = CGPoint.zero, letter: Character = "M", bend: CGPoint?
        func next() -> CGFloat { defer { i += 1 }; if i < all.count, case .number(let n) = all[i] { return n }; return 0 }
        while i < all.count {
            if case .letter(let c) = all[i] { letter = c; i += 1 }
            let isNear = letter.isLowercase
            func point() -> CGPoint { let x = next(), y = next(); return isNear ? CGPoint(x: at.x + x, y: at.y + y) : CGPoint(x: x, y: y) }
            var last: CGPoint?
            switch letter.uppercased() {
            case "M": at = point(); start = at; p.move(to: at); letter = isNear ? "l" : "L"
            case "L": at = point(); p.addLine(to: at)
            case "H": let x = next(); at.x = isNear ? at.x + x : x; p.addLine(to: at)
            case "V": let y = next(); at.y = isNear ? at.y + y : y; p.addLine(to: at)
            case "C": let a = point(), b = point(), c = point(); p.addCurve(to: c, control1: a, control2: b); last = b; at = c
            case "S": let a = bend.map { CGPoint(x: 2 * at.x - $0.x, y: 2 * at.y - $0.y) } ?? at, b = point(), c = point(); p.addCurve(to: c, control1: a, control2: b); last = b; at = c
            case "A":
                let r = next(); _ = next(); _ = next()
                let isLarge = next() > 0.5, isRight = next() > 0.5, to = point()
                arc(&p, at, to, r, isLarge, isRight); at = to
            case "Z": p.closeSubpath(); at = start
            default: i += 1
            }
            bend = last
        }
    }

    /// A round arc between two points.
    private static func arc(_ p: inout Path, _ a: CGPoint, _ b: CGPoint, _ radius: CGFloat, _ isLarge: Bool, _ isRight: Bool) {
        let dx = b.x - a.x, dy = b.y - a.y, d = hypot(dx, dy)
        guard d > 0 else { return }
        let r = max(radius, d / 2), h = (r * r - d * d / 4).squareRoot() * (isLarge == isRight ? -1 : 1)
        let c = CGPoint(x: (a.x + b.x) / 2 - h * dy / d, y: (a.y + b.y) / 2 + h * dx / d)
        p.addArc(center: c, radius: r, startAngle: .radians(atan2(a.y - c.y, a.x - c.x)), endAngle: .radians(atan2(b.y - c.y, b.x - c.x)), clockwise: !isRight)
    }
}
