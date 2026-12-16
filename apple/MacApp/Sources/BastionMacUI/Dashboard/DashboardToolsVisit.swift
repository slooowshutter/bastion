import BastionKit
import Foundation

/// One deliberate inventory read. The chats picked for the read must still
/// have the same owners when an answer arrives and when the page uses it.
@MainActor
final class DashboardToolsVisit {
    private struct Target: Equatable {
        let source: AppModel.ToolSource
        let nativeSession: Data
        let parent: Data
        let snapshot: UInt64?

        @MainActor init?(_ shown: ShownChat, app: AppModel) {
            guard let source = app.toolSource(shown), source.workspaceState == .ready,
                  let host = app.hosts[shown.hostID], let chat = host.work.chats.first(where: { $0.chatID == shown.chatID }),
                  !chat.agent.isEmpty, host.work.agents.count(where: { $0.agentID == chat.agent }) == 1,
                  let space = host.work.workspaces.first(where: { $0.workspaceID == shown.workspaceID }),
                  space.archivedMs == 0, space.moveID.isEmpty, space.movedToHostID.isEmpty, space.movedMs == 0, !space.hasError,
                  let project = host.work.projects.first(where: { $0.projectID == source.projectID }), !project.chief else { return nil }
            // Old snapshots may omit creation times altogether. Restrict those
            // lists to that exact host cursor, never a mix of known and missing.
            let times = [source.organizationCreated, source.projectCreated, source.workspaceCreated, source.chatCreated]
            guard times.allSatisfy({ $0 > 0 }) || times.allSatisfy({ $0 == 0 }) else { return nil }
            snapshot = source.chatCreated == 0 ? host.state.seq : nil
            self.source = source
            nativeSession = Data(chat.nativeSessionID.utf8)
            parent = Data(chat.parentChatID.utf8)
        }
    }

    private weak var app: AppModel?
    private let targets: [Target]

    init?(host: WorkHost, app: AppModel) {
        let id = host.chip.id
        let wanted = DashboardToolsSource.chatsToRead(host.work)
        var targets: [Target] = []
        for pick in wanted {
            guard let chat = host.work.chats.first(where: { $0.chatID == pick.chatID }) else { return nil }
            let shown = ShownChat(hostID: id, workspaceID: chat.workspaceID, chatID: chat.chatID)
            guard let target = Target(shown, app: app),
                  target.source.agent.utf8.elementsEqual(pick.agentID.utf8),
                  target.source.organization.organizationID.utf8.elementsEqual(pick.organizationID.utf8) else { continue }
            targets.append(target)
        }
        guard !targets.isEmpty else { return nil }
        self.app = app
        self.targets = targets
    }

    private func matches(_ target: Target) -> Bool {
        guard let app, let live = Target(target.source.shown, app: app) else { return false }
        return live == target && live.source.projectID.utf8.elementsEqual(target.source.projectID.utf8)
            && live.source.organization.organizationID.utf8.elementsEqual(target.source.organization.organizationID.utf8)
            && live.source.agent.utf8.elementsEqual(target.source.agent.utf8)
    }

    // A list that disappeared because its owner changed must not reappear
    // if the project is moved back while the same page remains open.
    private var retired = false

    var current: Bool {
        if !retired { retired = !targets.allSatisfy { matches($0) } }
        return !retired
    }

    func read(whileVisible visible: @MainActor () -> Bool) async -> [DashboardToolsList]? {
        guard let link = targets.first?.source.machine.connection,
              let generation = await link.chatActionGeneration else { return nil }
        var lists: [DashboardToolsList] = []
        for target in targets {
            guard !Task.isCancelled, visible(), matches(target) else { return nil }
            let source = target.source
            do {
                let list = try await link.listChatTools(
                    source.shown.chatID, generation: generation, expectedHostID: source.machine.welcome)
                guard !Task.isCancelled, visible(), matches(target) else { return nil }
                lists.append(DashboardToolsList(organizationID: source.organization.organizationID,
                                                agentID: source.agent, tools: list))
            } catch is CancellationError {
                return nil
            } catch {
                app?.log("Dashboard could not confirm a chat’s tools (\(type(of: error))).")
                return nil
            }
        }
        return current ? lists : nil
    }
}
