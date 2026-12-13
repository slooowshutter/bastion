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

    static func loaded(in state: ChatState) -> [Call] {
        let entries = Dictionary(grouping: state.entries, by: \.id)
        // A waiting request is absent from the history, but its item ID still
        // belongs to that request. Check uniqueness before filtering rows.
        let items = Dictionary(grouping: state.entries) { entry in
            if case .item(let item) = entry.body { return item.itemID }
            return entry.id
        }
        let rows = ChatRows.make(state, timeZone: .current, locale: .current)
        var results: [Call] = []
        for row in rows {
            guard case .tools(let tools) = row else { continue }
            for line in tools.lines where line.status != .waiting {
                guard !line.id.isEmpty, !line.id.unicodeScalars.contains(where: { $0.properties.isWhitespace || $0.properties.generalCategory == .control }),
                      items[line.id]?.count == 1, let matches = entries[line.id], matches.count == 1, let entry = matches.first,
                      case .item(let item) = entry.body, item.kind == .toolCall, !item.redacted,
                      entry.id.utf8.elementsEqual(item.itemID.utf8), item.itemID.utf8.elementsEqual(line.id.utf8),
                      item.status != .unspecified, item.toolKind != .unspecified else { continue }
                if case .UNRECOGNIZED = item.status { continue }
                if case .UNRECOGNIZED = item.toolKind { continue }
                results.append(Call(line: line, when: entry.tsMs, pending: item.status == .pending,
                                    inputCut: item.inputCut || line.inputJSON == #"{"cut":true}"#))
            }
        }
        return results.reversed()
    }

    struct Call: Identifiable {
        let line: ToolLine
        let when: UInt64
        let pending: Bool
        let inputCut: Bool
        var id: String { line.id }
        var failed: Bool { line.status == .failed || line.status == .declined }
        var status: String { line.status == .running ? "running" : line.status.label }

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

        var title: String {
            guard !pending, !inputCut, !line.name.isEmpty, !ToolCallText.sensitive(line.name),
                  !ToolCallText.sensitive(line.command), !ToolCallText.sensitive(line.inputJSON) else { return category }
            return String(line.name.unicodeScalars.prefix(Limits.toolTitleMax))
        }

        var input: String {
            if inputCut { return "Input was cut by the host." }
            if pending { return "Waiting for input…" }
            return line.inputJSON.isEmpty ? "No input recorded." : ToolCallText.safe(line.inputJSON)
        }

        var output: String {
            if line.status == .running { return "Waiting for the result…" }
            if line.outputCut { return "Output was cut by the host." }
            guard !line.output.isEmpty else { return failed ? "No error details recorded." : "No output recorded." }
            return ToolCallText.safe(line.output)
        }
    }
}
