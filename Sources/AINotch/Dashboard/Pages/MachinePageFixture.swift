import Foundation
import NotchCore

/// A made-up Mac for the page's pictures and checks; it goes through the page's own `make`. "normal" is a working afternoon
/// with an hour asleep at lunch.
@MainActor
enum MachinePageFixture {
    static let names = ["normal", "full", "warning", "idle", "empty", "first", "small", "long", "reading", "failed", "off"]
    static var clock: Double { ProductionFixture.clock }

    static func state(_ name: String, query: String = "", actions: [String: MachineStore.RowAction] = [:]) -> MachinePageState {
        var i = input(name)
        i.query = query; i.actions.merge(actions) { _, b in b }
        return MachinePageState.make(i)
    }

    static func memory(_ used: Double, _ compressed: Double, of total: Double = 48, _ pressure: Int32 = 1) -> MachineMemory {
        let gb = 1_073_741_824.0
        return MachineMemory(MemoryReading(total: UInt64(total * gb), available: UInt64((total - used) * gb), compressed: UInt64(compressed * gb), pressureLevel: pressure))
    }
    static func row(_ id: String, _ kind: MachineKind, _ title: String, _ mb: Int, _ state: MachineRowState, cpu: Double = 0, processes: Int = 1, whyNot: String? = nil) -> MachineRow {
        MachineRow(id: id, kind: kind, title: title, pid: 0, footprintMB: mb, state: state, canClose: whyNot == nil && kind.action != .none, whyNot: kind.action == .none ? "Shown only" : whyNot, cpuLastMinute: cpu, processCount: processes)
    }
    static func row(_ id: String, _ kind: MachineKind, _ mb: Int, _ state: MachineRowState, cpu: Double = 0, processes: Int = 1) -> MachineRow { row(id, kind, kind.label, mb, state, cpu: cpu, processes: processes) }

    static func input(_ name: String) -> MachinePageState.Input {
        var i = MachinePageState.Input(now: clock)
        i.lid = .init(isOn: true, line: LidAwakeStatus.active.line, isActive: true)
        i.snapshot.ok = true; i.snapshot.scannedAt = clock
        let emulator = row("emulator", .emulator, "Emulator \u{00B7} Pixel 9", 5400, .running, cpu: 0.34, processes: 3), metro = row("metro", .metro, "Metro :8081", 2300, .inUse, cpu: 0.08, processes: 9)
        let gradle = row("gradle", .gradle, 2900, .idle(minutes: 22), processes: 2), kotlin = row("kotlin", .kotlin, 1200, .idle(minutes: 22))
        let others = [row("simulator", .simulator, "iPhone 17 Pro", 1900, .running, cpu: 0.05, processes: 74), row("jest", .jest, "Jest --watch", 870, .idle(minutes: 31), processes: 4), row("watchman", .watchman, 240, .running), row("adb", .adb, 20, .running)]
        func past(_ hours: Double, _ total: Double, _ used: (Double) -> Double, _ compressed: (Double) -> Double, level: (Double) -> Int32 = { _ in 1 }, asleep: ClosedRange<Double>? = nil) {
            for s in stride(from: 0, through: hours * 3600, by: 30) where asleep.map({ !$0.contains(s / 3600) }) ?? true {
                let h = s / 3600, m = memory(min(used(h), total), compressed(h), of: total, level(h))
                i.history.add(m, level: MachineStore.level(m, warnBelowMB: i.config.warnBelowMB), at: clock - hours * 3600 + s)
            }
        }
        /// Builds come and go: a slow swell with a few steep hills, the same every time.
        func work(_ h: Double) -> Double { 1.5 * sin(h * 2.1) + 0.9 * sin(h * 5.3 + 1) + 0.35 * sin(h * 21) }
        func hill(_ h: Double, _ at: Double, _ wide: Double) -> Double { exp(-pow((h - at) / wide, 2)) }
        switch name {
        case "reading": i.hasScanned = false; i.snapshot.ok = false
        case "failed": i.snapshot.ok = false; i.snapshot.memory = memory(20, 2)
        case "off": i.isOn = false
        case "first":
            i.snapshot.memory = memory(21.3, 1.2); i.snapshot.rows = [metro]
            past(0.02, 48, { 20.9 + $0 * 20 }, { _ in 1.2 })
        case "small":
            i.snapshot.memory = memory(11.2, 2.9, of: 16); i.snapshot.rows = [metro, kotlin]
            i.lid = .init(isOn: false, canSwitch: false, line: LidAwakeStatus.off(.helperMissing).line)
            past(3, 16, { 10.2 + work($0) * 0.4 + 0.4 * $0 }, { 1.8 + $0 * 0.35 })
        case "full", "warning":
            let isFull = name == "full"
            i.snapshot.memory = isFull ? memory(46.6, 12.4, 4) : memory(45, 8.1, 2)
            i.snapshot.rows = [row("verify1", .verify, 7400, .running, cpu: 5.2, processes: 41), row("verify2", .verify, 6100, .running, cpu: 4.4, processes: 38), emulator, gradle, metro] + others.dropFirst(2)
            i.lid = .init(isOn: true, line: LidAwakeStatus.off(.hot).line, isTrouble: true)
            past(6.5, 48, { 24 + work($0) + 8 * hill($0, 2.2, 0.4) + (isFull ? 21 : 19.4) * hill($0, 6.5, 1.1) }, { 2 + 0.4 * $0 + (isFull ? 7.8 : 4) * hill($0, 6.5, 1) }, level: { $0 > 6.25 ? isFull ? 4 : 2 : $0 > 5.9 ? 2 : 1 })
        default:
            i.snapshot.memory = name == "idle" || name == "empty" ? memory(17.8, 1.9) : memory(31.4, 4.2)
            i.snapshot.rows = [emulator, gradle, metro] + [others[0], kotlin] + others.dropFirst()
            if name == "idle" { i.snapshot.rows = [gradle, kotlin, others[1]]; i.lid = .init(isOn: true, line: LidAwakeStatus.armed.line) }
            if name == "empty" { i.snapshot.rows = []; i.lid = .init(line: LidAwakeStatus.off(.off).line) }
            if name == "long" {
                // Every chat with its own servers.
                for k in 0..<36 { i.snapshot.rows.append(row("m\(k)", k % 3 == 2 ? .jest : .metro, k % 3 == 2 ? "Jest" : "Metro :\(8082 + k)", 800 - k * 20, k % 4 == 1 ? .idle(minutes: 16 + k) : .inUse, cpu: Double(k % 7) / 20, processes: 2 + k % 9)) }
                i.snapshot.rows.sort { $0.footprintMB > $1.footprintMB }
            }
            let end = Double(i.snapshot.memory!.usedTenths) / 10, rise = end - 22
            past(7.2, 48, { 22 + work($0) + rise * $0 / 7.2 - work(7.2) * hill($0, 7.2, 0.5) + 15 * hill($0, 2.9, 0.33) + 9 * hill($0, 6.1, 0.24) }, { 1.1 + 0.42 * $0 + 1.6 * hill($0, 3, 0.5) }, asleep: 3.9...4.8)
        }
        // The scan of now is in the history too, as in the app.
        if i.snapshot.ok, let m = i.snapshot.memory { i.history.add(m, level: MachineStore.level(m, warnBelowMB: i.config.warnBelowMB), at: clock) }
        return i
    }
}
