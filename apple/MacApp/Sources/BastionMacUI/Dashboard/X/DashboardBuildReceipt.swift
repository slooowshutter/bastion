import BastionKit
import Foundation

/// A Start reply normally precedes the creation of the workspace. Keep only the
/// identity needed to find this build again, never the owner's note or post.
struct DashboardBuildReceipt: Equatable {
    let source: DashboardIdeasItem.ID
    let askID: String
    let created: Int64
    let project: String
    let projectCreated: UInt64
    let agent: String
    var workspace: String
    var chat: String
    let connection: ObjectIdentifier?
    let generation: Int?
    var workspaceCreated: UInt64? = nil

    func acceptsWorkspace(in work: WorkState) -> Bool {
        guard !workspace.isEmpty else { return true }
        let spaces = work.workspaces.filter { $0.workspaceID == workspace }
        guard let space = spaces.first else { return workspaceCreated == nil }
        return spaces.count == 1 && space.workspaceID.utf8.elementsEqual(workspace.utf8)
            && space.projectID.utf8.elementsEqual(project.utf8)
            && (workspaceCreated == nil || workspaceCreated == space.createdMs)
            && (space.state == .ready || space.state == .creating) && space.archivedMs == 0
            && space.moveID.isEmpty && space.movedToHostID.isEmpty && space.movedMs == 0
    }

    func matches(_ ask: BNAsk) -> Bool {
        guard ask.askID.utf8.elementsEqual(askID.utf8), ask.createdMs == created,
              ask.sourceID.utf8.elementsEqual(source.key.id.utf8),
              ask.projectID.utf8.elementsEqual(project.utf8), ask.agent.utf8.elementsEqual(agent.utf8),
              workspace.isEmpty || workspace.utf8.elementsEqual(ask.workspaceID.utf8),
              chat.isEmpty || chat.utf8.elementsEqual(ask.chatID.utf8) else { return false }
        switch source {
        case .idea: return ask.door == "idea"
        case .post: return ask.door == "x_post"
        }
    }

    @MainActor func lookup(in app: AppModel, current: @MainActor () -> Bool) async throws -> BNAsks {
        let host = source.key.hostID
        guard let machine = LiveMachineTarget.resolve(host, in: app), !machine.welcome.isEmpty,
              connection == ObjectIdentifier(machine.connection), let generation else {
            throw ConnectionError.stopped
        }
        func valid() -> Bool {
            app.dashboardGeneration(host) == generation && LiveMachineTarget.resolve(host, in: app) == machine && current()
        }
        guard let live = await machine.connection.chatActionGeneration, valid() else {
            throw ConnectionError.stopped
        }
        var result = BNAsks()
        result.asks = try await machine.connection.listAsks(generation: live, expectedHostID: machine.welcome)
        guard valid() else { throw ConnectionError.stopped }
        return result
    }

    struct Action {
        let checking: Bool
        let message: String?
        let open: @MainActor () -> Void
        let leave: @MainActor () -> Void
    }
}
