import BastionKit
import SwiftUI

/// Read only while the title sheet is visible. The same chat ID can be in use
/// on two Macs, or survive replacing the watched session on one Mac.
struct PhoneAgentCalls {
    struct ID: Hashable, Identifiable {
        var id: Self { self }
        let ref: PhoneChatRef
        let host: String
        let connection: ObjectIdentifier
        let generation: Int
        let epoch: UInt32?
        let watch: ObjectIdentifier
        let project: String
        let projectCreated: UInt64
        let workspace: String
        let created: UInt64
        let branch: String
        let parent: String
        let agent: String
        let agentKind: Int?
        let agentRevision: Int?
        let model: String
        let organization: String
        let session: String
        let chatCreated: UInt64
    }

    let id: ID
    let connection: Connection
    let clock: PhoneToolClock?
    private let state: ChatState
    private let agents: [BNAgent]
    let agentName: String
    let modelName: String
    let replySource: @MainActor () -> PhoneChatReplies?
    // Rechecking the watch before and after a read needs only its identity.
    var calls: [Call] { Self.loaded(in: state) }

    func map(_ access: ChatToolAccess) -> AgentToolMap {
        AgentToolMap(access: access, state: state, agents: agents)
    }

    func matches(_ family: PhoneAgentFamily.ID) -> Bool {
        let target = family.target
        return id.ref.recordID == target.id.recordID && id.ref.chatID.utf8.elementsEqual(target.id.chatID.utf8)
            && id.host == target.pairing && id.connection == target.connection
            && id.generation == target.generation && id.epoch == target.epoch
            && id.project.utf8.elementsEqual(target.id.projectID.utf8) && id.projectCreated == target.projectCreated
            && id.organization == target.organization && id.workspace.utf8.elementsEqual(target.id.workspaceID.utf8)
            && id.created == target.workspaceCreated && id.branch == target.branch
            && id.parent.utf8.elementsEqual(target.chat.parent.utf8) && id.chatCreated == target.chat.created
            && id.agent.utf8.elementsEqual(target.chat.agent.utf8) && id.agentKind == target.chat.kind
            && id.model.utf8.elementsEqual(family.model) && id.session.utf8.elementsEqual(target.chat.native.utf8)
    }

    @MainActor init?(_ model: PhoneModel, values: ChatValues) {
        guard values.connected, !values.thread, !values.catchingUp, values.hostRow == nil,
              values.newerHost == nil, !model.chatCatchingUp,
              let record = values.recordID, !record.isEmpty, model.chatRecordID == record,
              let chat = model.chat, chat.chatID.utf8.elementsEqual(values.chatID.utf8), !chat.chatID.isEmpty,
              values.tabs.count(where: { $0.id == chat.chatID }) == 1,
              values.tabs.count(where: \.selected) == 1,
              values.tabs.first(where: \.selected)?.id.utf8.elementsEqual(chat.chatID.utf8) == true,
              let connection = model.connection(ofRecord: record) else { return nil }
        let hosts = model.hosts.filter { $0.id == record }
        guard hosts.count == 1, let host = hosts.first, host.state == .ready, host.row == nil, !host.catchingUp,
              let pairing = host.record.firstHostID, !pairing.isEmpty else { return nil }
        let spaces = host.work.workspaces.filter { $0.workspaceID == values.workspace.id }
        let projects = host.work.projects.filter { $0.projectID == values.projectID }
        let chats = host.work.chats.filter { $0.chatID == chat.chatID }
        let state = chat.state
        guard spaces.count == 1, let space = spaces.first, !space.workspaceID.isEmpty, space.state == .ready,
              space.createdMs == UInt64(exactly: values.workspace.created), space.branch == values.workspace.branch,
              space.workspaceID.utf8.elementsEqual(values.workspace.id.utf8), !space.projectID.isEmpty,
              space.projectID.utf8.elementsEqual(values.projectID.utf8),
              projects.count == 1, let project = projects.first, !project.chief, !host.work.isChiefWorkspace(space.workspaceID),
              project.projectID.utf8.elementsEqual(space.projectID.utf8),
              chats.count == 1, let row = chats.first, row.workspaceID.utf8.elementsEqual(space.workspaceID.utf8),
              row.chatID.utf8.elementsEqual(chat.chatID.utf8), row.model.utf8.elementsEqual(values.modelID.utf8),
              row.lastSeq > 0 || state.lastSeq == 0,
              state.lastSeq >= row.lastSeq, state.approvals.count == Int(row.pendingApprovals) else { return nil }
        var seen = state.chat
        seen.lastSeq = row.lastSeq
        seen.activeMs = row.activeMs
        let agentID = AgentKinds.orClaude(row.agent)
        let agents = host.work.agents.filter { $0.agentID == agentID }
        guard seen == row, seen.chatID.utf8.elementsEqual(row.chatID.utf8), seen.agent.utf8.elementsEqual(row.agent.utf8),
              seen.workspaceID.utf8.elementsEqual(space.workspaceID.utf8),
              agents.count <= 1, agents.first?.agentID.utf8.elementsEqual(agentID.utf8) != false else { return nil }
        if !row.parentChatID.isEmpty {
            let parents = host.work.chats.filter { $0.chatID == row.parentChatID }
            guard row.parentChatID != row.chatID, parents.count == 1, parents.first?.workspaceID == row.workspaceID else { return nil }
        }
        self.state = state
        self.connection = connection
        self.agents = host.work.agents
        agentName = AgentKinds.name(ofAgent: row.agent, in: host.work.agents)
        modelName = values.model
        id = ID(ref: PhoneChatRef(recordID: record, chatID: row.chatID), host: pairing,
                connection: ObjectIdentifier(connection), generation: model.modelListsConnection[record, default: 0],
                epoch: host.host.epoch, watch: ObjectIdentifier(chat), project: space.projectID, projectCreated: project.createdMs,
                workspace: space.workspaceID, created: space.createdMs, branch: space.branch,
                parent: row.parentChatID, agent: row.agent, agentKind: agents.first?.kind.rawValue,
                agentRevision: agents.first?.hashValue, model: row.model,
                organization: project.organizationID, session: row.nativeSessionID, chatCreated: row.createdMs)
        let current = id
        replySource = { [weak model, tabs = values.tabs] in
            guard let model else { return nil }
            return PhoneChatReplies(model, current: current, connection: connection, tabs: tabs)
        }
        clock = state.sessionState == .running && state.lastSeq > 0
            ? PhoneToolClock(model, owner: id, sequence: state.lastSeq, generation: host.commandGeneration) : nil
    }

    typealias Call = LoadedToolCall

    static func loaded(in state: ChatState) -> [Call] {
        let rows = ChatRows.make(state, timeZone: .current, locale: .current)
        return Array(LoadedToolCall.history(in: state, rows: rows).reversed())
    }
}

extension LoadedToolCall {
    var category: String {
        switch line.verb {
        case "Read": "Read"
        case "Edited": "Edit"
        case "Searched": "Search"
        case "Ran": "Terminal"
        case "Fetched": "Web"
        case "Asked an agent": "Sub-agent"
        case "Asked": "Question"
        case "Planned": "Plan"
        default: "Other"
        }
    }

    var title: String { shortName ?? category }
}
