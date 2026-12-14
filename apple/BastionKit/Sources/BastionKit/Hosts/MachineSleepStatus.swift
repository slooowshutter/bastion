import Foundation

/// A health report is a snapshot. A setting alone does not establish that a sleep hold is active.
public struct MachineSleepStatus: Equatable, Sendable {
    public let text: String
    public let warning: Bool
    public let mode: BNKeepAwake

    public init?(_ health: BNMachineHealth, running: Int?) {
        let mode = MachineHealthWords.keepAwake(health)
        guard health.os == "macos", MachineHealthWords.keepAwakeChoices.contains(where: { $0.value == mode }) else {
            return nil
        }
        self.mode = mode
        let active = running.flatMap { $0 > 0 ? $0 : nil }
        if health.awakeHeld {
            warning = false
            switch mode {
            case .always: text = "Kept awake all the time"
            case .whileWorkRuns: text = "Kept awake while work runs"
            default: text = "Held awake at last check"
            }
        } else if mode == .off {
            let rows = health.comeBack.filter { $0.id == "sleep" }
            let row = rows.count == 1 ? rows.first : nil
            if row?.state == .on && row?.good == true {
                text = "Idle sleep disabled by macOS"
                warning = false
            } else if row?.state == .off && row?.good == false {
                if let active {
                    text = "Can sleep while \(MachineHealthWords.count(active, "agent")) \(active == 1 ? "works" : "work")"
                    warning = true
                } else {
                    text = "Can sleep when idle"
                    warning = false
                }
            } else {
                text = "Keep awake off · Sleep setting unknown"
                warning = active != nil
            }
        } else {
            warning = mode == .always || active != nil
            text = warning ? "No sleep hold at last check" : "Set to stay awake while work runs"
        }
    }
}
