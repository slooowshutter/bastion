import BastionKit
import Foundation

/// A retained menu row must still refer to the listener and workspace that drew it.
struct StatusPortTarget: Equatable {
    let tree: String?
    private let visit: Visit
    private let port: UInt16
    private let pid: UInt32
    private let command: Data
    private let address: Data

    private struct Visit: Equatable {
        let machine: LiveMachineTarget
        let generation: Int
        let epoch: UInt32
        let key: ReviewController.Key
        let editor: UUID
        let workspaceCreated: UInt64
        let projectID: String
        let projectCreated: UInt64?
        let branch: Data

        @MainActor init?(_ selection: WorkSelection, in app: AppModel) {
            let space = selection.workspace
            let hostID = selection.hostID
            let id = space.workspaceID
            let key = ReviewController.Key(hostID: hostID, workspaceID: id)
            guard let machine = LiveMachineTarget.resolve(hostID, in: app),
                  app.review.connection(hostID) === machine.connection,
                  let host = app.hosts[hostID], let epoch = host.state.epoch,
                  let generation = app.dashboardGeneration(hostID),
                  app.review.key == key, app.review.movedReason(key) == nil,
                  BastionID.isValid(id), space.createdMs > 0, space.state == .ready, space.archivedMs == 0,
                  space.moveID.isEmpty, space.movedToHostID.isEmpty, space.movedMs == 0,
                  host.work.workspaces.filter({ $0.workspaceID == id }) == [space],
                  !app.hosts.contains(where: { $0.key != hostID && $0.value.work.workspaces.contains { $0.workspaceID == id } })
            else { return nil }
            self.machine = machine
            self.generation = generation
            self.epoch = epoch
            self.key = key
            editor = app.review.artifactVisit
            workspaceCreated = space.createdMs
            projectID = space.projectID
            projectCreated = selection.project?.createdMs
            branch = Data(space.branch.utf8)
        }
    }

    @MainActor static func rows(for selection: WorkSelection, in app: AppModel) -> [AppStatusState.Port] {
        let id = selection.workspace.workspaceID
        let ports = app.review.ports(selection.hostID)
        guard let listeners = ports.byWorkspace[id], !listeners.isEmpty else { return [] }
        let visit = Visit(selection, in: app)
        let hasSources = app.pairing.protocolVersion(ofHost: selection.hostID) == Limits.protocolVersion
        return listeners.compactMap { listener in
            guard let port = UInt16(exactly: listener.port), port > 0 else { return nil }
            var row = AppStatusState.Port(port: port, command: displayCommand(listener.command))
            guard let visit, listeners.count(where: { $0.port == listener.port }) == 1,
                  !ports.byWorkspace.contains(where: { $0.key != id && $0.value.contains { $0.port == listener.port } })
            else { return row }
            let tree = hasSources ? ports.treeLabel(workspaceID: id, listener: listener) : nil
            row.target = Self(tree: tree, visit: visit, port: port, pid: listener.pid,
                              command: Data(listener.command.utf8), address: Data(listener.address.utf8))
            return row
        }
    }

    private static func displayCommand(_ value: String) -> String {
        guard value.unicodeScalars.count <= Limits.portCommandMaxChars,
              let first = value.first, first.isLetter || first.isNumber,
              value.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "._+-".contains($0)) }),
              !ToolCallText.sensitive(value) else { return "" }
        return value
    }

    @MainActor private func current(in app: AppModel) -> Bool {
        guard let selected = app.work.selected else { return false }
        return Self.rows(for: selected, in: app).contains { $0.target == self }
    }

    @MainActor func open(in app: AppModel) {
        guard current(in: app) else { return }
        Task { [weak app] in
            guard let app else { return }
            await app.review.openPort(port, of: visit.key, preview: nil, verifiedMachine: visit.machine.record) {
                !Task.isCancelled && current(in: app)
            }
        }
    }
}
