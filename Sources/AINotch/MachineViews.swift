import SwiftUI

/// The words of the Machine page.
enum MachineWords {
    static func button(_ row: MachineRow, _ action: MachineStore.RowAction?) -> String {
        let isShutDown = row.kind.action == .shutDown
        switch action {
        case .confirm?: return isShutDown ? "Confirm shut down" : "Confirm close"
        case .closing?: return isShutDown ? "Shutting down…" : "Closing…"
        case .forceQuit?: return "Force quit"
        case .confirmForce?: return "Confirm force quit"
        case .failed?: return "Not closed"
        case nil: return isShutDown ? "Shut down" : "Close"
        }
    }
    static func isUrgent(_ action: MachineStore.RowAction?) -> Bool { action == .confirm || action == .confirmForce || action == .forceQuit }
    static func bulk(_ rows: [MachineRow], isArmed: Bool) -> String {
        isArmed ? "Confirm close \(rows.count)" : "Close idle · \(rows.count) · \(MachineStore.size(rows.reduce(0) { $0 + $1.footprintMB }))"
    }
    static func processes(_ row: MachineRow) -> String { row.processCount == 1 ? "1 process" : "\(row.processCount) processes" }
    static func cpu(_ row: MachineRow) -> String { "\(Int(row.cpuLastMinute * 100))% CPU" }
    static func pressure(_ pressure: MachineMemory.Pressure) -> String {
        switch pressure {
        case .normal: return "normal"
        case .warning: return "warning"
        case .critical: return "critical"
        }
    }
    static let lidAbout = "Keeps the Mac awake with the lid closed, only while an agent or a build works and for 2 minutes after. On battery it stops at \(LidAwakePlan.lowBattery)% charge, or when the Mac runs hot. Needs AI Notch's helper (Setup). The Mac gets warm shut in a bag: do not carry it like that."
}
