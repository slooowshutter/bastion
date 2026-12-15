import BastionKit

/// Keep only a terminal's position in the host list and its verified workspace.
/// A shell's name and title can contain commands or private paths.
struct DashboardMachineTerminals: Equatable {
    struct Row: Identifiable, Equatable {
        let id: String
        let number: Int
        let workspace: String?
    }

    let rows: [Row]
    let complete: Bool

    var summary: String {
        guard complete else { return "Terminal commands running at last check (partial)" }
        switch rows.count {
        case 0: return "No terminal commands running at last check"
        case 1: return "1 terminal running a command at last check"
        default: return "\(rows.count) terminals running commands at last check"
        }
    }
}

extension DashboardMachinesSource {
    func terminalReport(_ id: String) -> DashboardMachineTerminals? {
        guard let app, let host = verifiedHost(id), app.dashboardGeneration(id) != nil,
              LiveMachineTarget.resolve(id, in: app)?.connection === host.connection,
              let activity = host.state.terminalActivity() else { return nil }
        if activity.running.isEmpty {
            return activity.complete ? DashboardMachineTerminals(rows: [], complete: true) : nil
        }
        let running = Set(activity.running.map(\.id))
        let names = activity.workspaceNames(in: host.work)
        var rows: [DashboardMachineTerminals.Row] = []
        for (index, terminal) in host.state.terminals.enumerated() where running.contains(terminal.id) {
            let workspace = names[terminal.id]
            guard terminal.workspaceID.isEmpty || workspace != nil else { continue }
            rows.append(.init(id: terminal.id, number: index + 1, workspace: workspace))
        }
        let complete = activity.complete && rows.count == activity.running.count
        guard complete || !rows.isEmpty else { return nil }
        return DashboardMachineTerminals(rows: rows, complete: complete)
    }
}
