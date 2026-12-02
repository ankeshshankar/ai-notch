import Foundation

/// One finger on the trackpad in one frame: its id and where it is, normalised 0...1 on the pad.
public struct TouchPoint: Equatable, Sendable {
    public var id: Int
    public var x: Double
    public var y: Double
    public init(id: Int, x: Double, y: Double) { self.id = id; self.x = x; self.y = y }
}

/// All the fingers touching at one moment. An empty frame is "all fingers up".
public struct TouchFrame: Equatable, Sendable {
    public var time: Double
    public var points: [TouchPoint]
    public init(time: Double, points: [TouchPoint]) { self.time = time; self.points = points }
}

/// Tells a tap with N fingers from everything else the trackpad does. A tap is: N fingers down
/// and all up again within `maxDuration` of the first one touching, no finger ever moving more
/// than `maxMovement` of the pad from where it landed, and their centre not drifting more than
/// that either. A system four-finger swipe (fingers travel), a pinch (fingers move in while the
/// centre stays) and a rest (fingers stay down) never qualify; a fifth finger spoils the tap.
public struct TapDetector: Sendable {
    public struct Config: Equatable, Sendable {
        public var fingers = 4
        public var maxDuration = 0.25
        public var maxMovement = 0.03
        public init(fingers: Int = 4, maxDuration: Double = 0.25, maxMovement: Double = 0.03) {
            self.fingers = fingers; self.maxDuration = maxDuration; self.maxMovement = maxMovement
        }
    }

    public var config: Config
    private var startedAt: Double?
    private var reached = false
    private var spoiled = false
    private var landing: [Int: (x: Double, y: Double)] = [:]
    private var centreLanding: (x: Double, y: Double)?

    public init(config: Config = Config()) { self.config = config }

    private mutating func reset() {
        startedAt = nil; reached = false; spoiled = false; landing = [:]; centreLanding = nil
    }

    /// Feeds one frame; true on the frame that completes a tap.
    public mutating func feed(_ frame: TouchFrame) -> Bool {
        let count = frame.points.count
        if count == 0 {
            defer { reset() }
            guard let start = startedAt, reached, !spoiled else { return false }
            return frame.time - start <= config.maxDuration
        }
        if startedAt == nil { startedAt = frame.time }
        guard !spoiled else { return false }
        if frame.time - (startedAt ?? frame.time) > config.maxDuration { spoiled = true; return false }
        if count > config.fingers { spoiled = true; return false }
        // Each finger's own travel from where it landed.
        for point in frame.points {
            if let first = landing[point.id] {
                if hypot(point.x - first.x, point.y - first.y) > config.maxMovement { spoiled = true; return false }
            } else {
                landing[point.id] = (point.x, point.y)
            }
        }
        if count == config.fingers {
            let centre = (x: frame.points.map(\.x).reduce(0, +) / Double(count), y: frame.points.map(\.y).reduce(0, +) / Double(count))
            if let first = centreLanding {
                if hypot(centre.x - first.x, centre.y - first.y) > config.maxMovement { spoiled = true; return false }
            } else {
                centreLanding = centre
            }
            reached = true
        }
        return false
    }
}
