import Foundation

/// The memory since the app started, from the scans the machine guard makes anyway: it asks for none of its own, and nothing
/// of it is written down. However long the app runs it stays at a few hundred points: when it is full, two neighbours become
/// one that keeps the higher of both, so a short peak is never lost.
struct MachineHistory: Equatable, Sendable {
    struct Sample: Equatable, Sendable {
        /// The first and the last scan in it.
        var at: Double, until: Double
        /// The most of them, in tenths of a GB.
        var used: Int, compressed: Int
        var level: MachineStore.Level
        /// Nobody scanned before it: the Mac slept, or the guard was off.
        var isAfterGap = false
    }
    struct Peak: Equatable, Sendable { var used: Int, at: Double }

    static let most = 480, firstStep = 10.0, gap = 60.0
    private(set) var samples: [Sample] = []
    /// Seconds one sample stands for.
    private(set) var step = Self.firstStep
    private(set) var peak: Peak?

    var start: Double? { samples.first?.at }

    mutating func add(_ memory: MachineMemory, level: MachineStore.Level, at now: Double) {
        // The clock was set back: what is there has no place on the line any more.
        if let last = samples.last, now < last.until - Self.gap { self = MachineHistory() }
        let now = max(now, samples.last?.until ?? now), used = memory.usedTenths
        if peak.map({ used > $0.used }) ?? true { peak = Peak(used: used, at: now) }
        if let i = samples.indices.last, now - samples[i].until <= Self.gap, now - samples[i].at < step {
            samples[i] = Self.joined(samples[i], Sample(at: now, until: now, used: used, compressed: memory.compressedTenths, level: level))
            return
        }
        samples.append(Sample(at: now, until: now, used: used, compressed: memory.compressedTenths, level: level, isAfterGap: samples.last.map { now - $0.until > Self.gap } ?? false))
        if samples.count > Self.most { thin() }
    }

    private static func joined(_ a: Sample, _ b: Sample) -> Sample {
        Sample(at: a.at, until: b.until, used: max(a.used, b.used), compressed: max(a.compressed, b.compressed), level: max(a.level, b.level), isAfterGap: a.isAfterGap)
    }
    /// Half as many, each for twice the time; never across a gap.
    private mutating func thin() {
        step *= 2
        var next: [Sample] = []
        for s in samples {
            if let last = next.last, !s.isAfterGap, s.until - last.at < step { next[next.count - 1] = Self.joined(last, s) } else { next.append(s) }
        }
        // Nothing but gaps: the oldest goes.
        samples = Array(next.suffix(Self.most * 3 / 4))
    }
}

/// The history in an object of its own: the notch does not wait for it.
@MainActor
final class MachineTrail: ObservableObject {
    @Published private(set) var history = MachineHistory()
    /// A scan has come back, whatever it found.
    private(set) var hasScanned = false

    func took(_ memory: MachineMemory?, level: MachineStore.Level, at now: Double) {
        hasScanned = true
        if let memory { history.add(memory, level: level, at: now) }
    }
    func clear() { hasScanned = false; history = MachineHistory() }
}
