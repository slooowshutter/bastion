import BastionKit
import Foundation

extension TerminalActivity {
    var machinesLine: String {
        let count = running.count
        if count == 0 { return complete ? "No terminal commands running at last check" : "Terminal check incomplete" }
        let work = count == 1 ? "1 terminal running a command" : "\(count) terminals running commands"
        return complete ? "\(work) at last check" : "\(work) · partial check"
    }
}

extension PhoneMachineDetails {
    struct Terminal: Identifiable {
        let id: String
        let line: String

        /// Shell titles and folders are untrusted. Only the Mac's workspace list can supply a name.
        static func running(on link: PhoneMachineLink) -> [Self] {
            guard let report = link.host.host.terminalActivity(), !report.running.isEmpty else { return [] }
            let names = report.workspaceNames(in: link.host.work)
            return report.running.enumerated().map { index, terminal in
                let parts = ["Terminal \(index + 1)", names[terminal.id], "Running at last check"]
                return Self(id: terminal.id, line: parts.compactMap { $0 }.joined(separator: " · "))
            }
        }
    }
}
