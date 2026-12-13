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
        let workspace: String
        let created: UInt64
        let branch: String
        let parent: String
        let agent: String
        let session: String
        let chatCreated: UInt64
    }

    let id: ID
    let calls: [Call]

    @MainActor init?(_ model: PhoneModel, values: ChatValues) {
        guard values.connected, !values.thread, !values.catchingUp, values.hostRow == nil,
              values.newerHost == nil, !model.chatCatchingUp,
              let record = values.recordID, !record.isEmpty, model.chatRecordID == record,
              let chat = model.chat, chat.chatID == values.chatID, !chat.chatID.isEmpty,
              values.tabs.filter(\.selected).map(\.id) == [chat.chatID],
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
              !space.projectID.isEmpty, space.projectID == values.projectID,
              projects.count == 1, projects.first?.chief == false, !host.work.isChiefWorkspace(space.workspaceID),
              chats.count == 1, let row = chats.first, row.workspaceID == space.workspaceID, row.lastSeq > 0,
              state.lastSeq >= row.lastSeq, state.approvals.count == Int(row.pendingApprovals) else { return nil }
        var seen = state.chat
        seen.lastSeq = row.lastSeq
        seen.activeMs = row.activeMs
        guard seen == row else { return nil }
        if !row.parentChatID.isEmpty {
            let parents = host.work.chats.filter { $0.chatID == row.parentChatID }
            guard row.parentChatID != row.chatID, parents.count == 1, parents.first?.workspaceID == row.workspaceID else { return nil }
        }
        calls = Self.loaded(in: state)
        guard !calls.isEmpty else { return nil }
        id = ID(ref: PhoneChatRef(recordID: record, chatID: row.chatID), host: pairing,
                connection: ObjectIdentifier(connection), generation: model.modelListsConnection[record, default: 0],
                epoch: host.host.epoch, watch: ObjectIdentifier(chat), project: space.projectID,
                workspace: space.workspaceID, created: space.createdMs, branch: space.branch,
                parent: row.parentChatID, agent: row.agent, session: row.nativeSessionID, chatCreated: row.createdMs)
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
