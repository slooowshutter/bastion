import Foundation

/// Commands seen at the last host check. Other live shells can be unreported.
public struct TerminalActivity: Equatable, Sendable {
    public let running: [TerminalRecord]
    public let complete: Bool

    /// A workspace can be archived, moved or replaced while its terminal is still listed.
    public func workspaceNames(in work: WorkState) -> [String: String] {
        let spaces = Dictionary(grouping: work.workspaces, by: \.workspaceID)
        let projects = Dictionary(grouping: work.projects, by: \.projectID)
        var names: [String: String] = [:]
        for terminal in running {
            let id = terminal.workspaceID
            guard let matches = spaces[id], matches.count == 1, let space = matches.first,
                  space.state == .ready, space.createdMs > 0, space.createdMs <= terminal.createdMs,
                  space.archivedMs == 0, space.movedMs == 0, space.moveID.isEmpty, space.movedToHostID.isEmpty,
                  space.chiefThreadID.isEmpty, !work.isChiefWorkspace(id), BastionID.isValid(space.projectID),
                  let owners = projects[space.projectID], owners.count == 1, let project = owners.first,
                  !project.chief, project.kind == .git || project.kind == .folder,
                  project.createdMs > 0, project.createdMs <= space.createdMs else { continue }
            let name = space.title.isEmpty ? space.name : space.title
            guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !name.contains("/"), !name.contains("\\"), !ToolCallText.sensitive(name),
                  !name.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) else { continue }
            names[terminal.id] = name
        }
        return names
    }
}

extension HostState {
    public func terminalActivity(workspaceID: String? = nil) -> TerminalActivity? {
        guard let epoch, epoch > 0 else { return nil }
        if let workspaceID, !BastionID.isValid(workspaceID) { return nil }

        // Check identity on the whole Mac before narrowing to one workspace.
        let groups = Dictionary(grouping: terminals, by: \.id)
        var running: [TerminalRecord] = []
        var complete = true
        var sampled = false
        for row in terminals {
            if let workspaceID, row.workspaceID != workspaceID { continue }
            if case .exited = row.state { continue }
            guard row.state == .running, row.epoch > 0, row.createdMs > 0,
                  BastionID.isValid(row.id), groups[row.id]?.count == 1,
                  row.workspaceID.isEmpty || BastionID.isValid(row.workspaceID),
                  let active = row.foregroundCommand else {
                complete = false
                continue
            }
            sampled = true
            if active { running.append(row) }
        }
        guard sampled else { return nil }
        return TerminalActivity(running: running, complete: complete)
    }
}
