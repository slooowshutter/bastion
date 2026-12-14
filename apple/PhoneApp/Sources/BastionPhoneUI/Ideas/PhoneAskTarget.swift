import BastionKit
import Foundation

/// Keep the ask and the paired Mac that rendered it until the tap is checked.
@MainActor
struct PhoneAskTarget {
    private let owner: Int
    private let version: Int
    private let machine: PhoneMachineLink.ID
    private let asks: [BNAsk]
    private let work: WorkState

    init?(_ model: PhoneModel, store: XStore) {
        guard store.asksList == .loaded, !store.olderHost, store.host.isReady(),
              let record = model.hosts.first?.id, let connection = model.connection(ofRecord: record),
              let link = PhoneMachineLink(record, hosts: model.hosts, connection: connection,
                                          generation: model.modelListsConnection[record, default: 0]),
              link.id.epoch != nil, link.id.commandGeneration > 0 else { return nil }
        owner = store.hostVersion
        version = store.buildVersion
        machine = link.id
        asks = store.asks
        work = link.host.work
    }

    func selection(_ id: String, rows: [PhoneDrawerRow], model: PhoneModel, store: XStore) -> (row: PhoneDrawerRow, chatID: String)? {
        guard let live = Self(model, store: store), owner == live.owner, version == live.version, machine == live.machine,
              let shown = destination(id), let current = live.destination(id),
              shown.ask == current.ask, shown.project == current.project,
              shown.space.createdMs == current.space.createdMs, shown.space.branch == current.space.branch,
              shown.space.label == current.space.label, shown.chat.createdMs == current.chat.createdMs,
              shown.chat.chatID.utf8.elementsEqual(current.chat.chatID.utf8),
              let row = rows.first(where: { $0.recordID == machine.source.recordID && $0.workspace.id == shown.space.workspaceID }),
              row.projectID == shown.project.projectID, row.fromSyncedHost, row.menu?.ready == true,
              PhoneRoot.canOpenAgent(row, chatID: shown.chat.chatID, in: model.hosts),
              row.containsChat(shown.chat.chatID, on: model.hosts) else { return nil }
        return (row, shown.chat.chatID)
    }

    private func destination(_ id: String) -> (ask: BNAsk, project: BNProject, space: BNWorkspace, chat: BNChat)? {
        guard BastionID.isValid(id), asks.count(where: { $0.askID == id }) == 1,
              let ask = asks.first(where: { $0.askID == id }), ask.state == "started",
              !ask.projectID.isEmpty, !ask.workspaceID.isEmpty,
              work.projects.count(where: { $0.projectID == ask.projectID }) == 1,
              let project = work.projects.first(where: { $0.projectID.utf8.elementsEqual(ask.projectID.utf8) }),
              project.kind == .git, !project.chief,
              work.workspaces.count(where: { $0.workspaceID == ask.workspaceID }) == 1,
              let space = work.workspaces.first(where: { $0.workspaceID.utf8.elementsEqual(ask.workspaceID.utf8) }),
              space.projectID.utf8.elementsEqual(ask.projectID.utf8), space.state == .ready else { return nil }

        // Only legacy asks without a chat ID can use the workspace's sole chat.
        let matches = work.chats.filter { ask.chatID.isEmpty ? $0.workspaceID == space.workspaceID : $0.chatID == ask.chatID }
        guard matches.count == 1, let chat = matches.first, !chat.chatID.isEmpty,
              chat.workspaceID.utf8.elementsEqual(ask.workspaceID.utf8), chat.parentChatID.isEmpty,
              ask.chatID.isEmpty || chat.chatID.utf8.elementsEqual(ask.chatID.utf8),
              ask.agent.isEmpty || ask.agent == AgentKinds.orClaude(chat.agent),
              work.chats.count(where: { $0.chatID == chat.chatID }) == 1 else { return nil }
        return (ask, project, space, chat)
    }
}
