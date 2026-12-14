import BastionKit
import Foundation

/// A file history follows a workspace across tab switches, never across a
/// replacement workspace or a new connection. Only paths go into the stack.
struct ReviewFileHistory {
    struct Owner: Equatable {
        let host: Data
        let workspace: Data
        let workspaceCreated: UInt64
        let project: Data
        let projectCreated: UInt64
        let branch: Data
        let connection: ObjectIdentifier?
        let generation: Int?
        let epoch: UInt32?
        let welcome: Data?

        @MainActor init?(_ key: ReviewController.Key, review: ReviewController) {
            let hosts = review.hosts().filter { $0.chip.id == key.hostID }
            guard review.isReady(key.hostID), hosts.count == 1, let machine = hosts.first,
                  machine.chip.id.utf8.elementsEqual(key.hostID.utf8) else { return nil }
            let spaces = machine.work.workspaces.filter { $0.workspaceID == key.workspaceID }
            guard spaces.count == 1, let space = spaces.first, space.state == .ready, space.archivedMs == 0,
                  space.workspaceID.utf8.elementsEqual(key.workspaceID.utf8) else { return nil }
            let projects = machine.work.projects.filter { $0.projectID == space.projectID }
            guard projects.count == 1, let source = projects.first, !source.chief,
                  source.projectID.utf8.elementsEqual(space.projectID.utf8) else { return nil }
            let socket = review.connection(key.hostID)
            let app = review.feedApp
            if let app {
                guard app.review === review, let live = LiveMachineTarget.resolve(key.hostID, in: app),
                      live.connection === socket, let generation = app.dashboardGeneration(key.hostID),
                      let epoch = app.hosts[key.hostID]?.state.epoch else { return nil }
                self.generation = generation
                self.epoch = epoch
                welcome = Data(live.welcome.utf8)
            } else {
                guard socket != nil || review.sample != nil else { return nil }
                generation = nil
                epoch = nil
                welcome = nil
            }
            host = Data(key.hostID.utf8)
            workspace = Data(key.workspaceID.utf8)
            workspaceCreated = space.createdMs
            project = Data(space.projectID.utf8)
            projectCreated = source.createdMs
            branch = Data(space.branch.utf8)
            connection = socket.map(ObjectIdentifier.init)
        }

        func matches(_ selection: WorkSelection) -> Bool {
            host.elementsEqual(selection.hostID.utf8) && workspace.elementsEqual(selection.workspace.workspaceID.utf8)
                && project.elementsEqual(selection.workspace.projectID.utf8) && workspaceCreated == selection.workspace.createdMs
                && branch.elementsEqual(selection.workspace.branch.utf8)
                && selection.project?.createdMs == projectCreated && selection.project?.projectID.utf8.elementsEqual(project) == true
        }
    }

    let owner: Owner
    var paths: [String] = []
}
