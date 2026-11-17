import Foundation

/// How the workspaces are laid out on the first screen: by group, and inside
/// a group by state, then the newest first.
enum PhoneWorkspaceOrder {
    /// The workspaces in the order of the screen.
    static func ordered(_ workspaces: [PhoneWorkspace]) -> [PhoneWorkspace] {
        workspaces.sorted {
            ($0.group.rawValue, $0.state.rawValue, -$0.created) < ($1.group.rawValue, $1.state.rawValue, -$1.created)
        }
    }

    /// The groups that have a workspace, in order.
    static func groups(_ workspaces: [PhoneWorkspace]) -> [(group: PhoneGroup, rows: [PhoneWorkspace])] {
        let sorted = ordered(workspaces)
        return PhoneGroup.allCases.compactMap { group in
            let rows = sorted.filter { $0.group == group }
            return rows.isEmpty ? nil : (group, rows)
        }
    }
}
