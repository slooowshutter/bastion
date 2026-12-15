import BastionKit
import Foundation

extension PhoneDrawerValues {
    // Chat IDs have to be unique across workspaces on the same Mac.
    var chatCounts: [PhoneChatRef: Int] {
        var counts: [PhoneChatRef: Int] = [:]
        for row in rows {
            for chat in row.chats {
                counts[PhoneChatRef(recordID: row.recordID, chatID: chat.id), default: 0] += 1
            }
        }
        return counts
    }
}

struct PhoneDrawerSearchChat: Identifiable {
    struct ID: Hashable {
        let row: String
        let chat: String
    }

    let row: PhoneDrawerRow
    let chat: PhoneDrawerChat
    let machine: String
    let detail: String
    let source: PhoneDrawerGroups?

    var id: ID { ID(row: row.id, chat: chat.id) }

    static func find(_ query: String, in values: PhoneDrawerValues) -> [Self] {
        guard let terms = PhoneDrawerSearchTerms(query) else { return [] }
        let hosts = Dictionary(grouping: values.groupHosts, by: \.recordID)
        let rows = Dictionary(grouping: values.rows, by: \.id)
        let counts = values.chatCounts
        var results: [Self] = []
        for row in values.rows where row.chats.count > 1 {
            let owners = hosts[row.recordID]
            let owner = owners?.first
            let current = owners?.count == 1 && owner?.current == true && owner?.connectionID != nil
                && owner?.hostID?.isEmpty == false && row.fromSyncedHost && rows[row.id]?.count == 1
                && !row.recordID.isEmpty && !row.workspace.id.isEmpty && !row.projectID.isEmpty
            let machine = owner?.machine ?? row.workspace.machine.name
            let detail = "\(row.workspace.name) · \(machine)"
            // A workspace query must not redirect Return to one of its children.
            let subtitle = current && row.menu?.ready == true && !terms.matches(detail) ? detail : ""
            func unique(_ chat: PhoneDrawerChat) -> Bool {
                counts[PhoneChatRef(recordID: row.recordID, chatID: chat.id)] == 1
            }
            let matches = terms.matches(row.chats, title: \.title, detail: {
                unique($0) ? subtitle : ""
            }, requireTitleWord: true)
            for chat in matches where !chat.id.isEmpty {
                let source = current && unique(chat) ? owner : nil
                results.append(Self(row: row, chat: chat, machine: machine, detail: detail, source: source))
            }
        }
        return results
    }

    @MainActor func open(actions: PhoneDrawerActions, dismiss: () -> Void) {
        guard actions.searchActions != nil else {
            dismiss()
            actions.openWorkspace(row, chat.id)
            return
        }
        guard let source else { return }
        row.openSelection(chat, source: source, actions: actions, dismiss: dismiss)
    }
}

extension PhoneDrawerRow {
    /// The workspace dot can belong to a different chat than the newest one.
    @MainActor func chatForStatus(on owner: PhoneDrawerGroups, in model: PhoneModel) -> String? {
        guard fromSyncedHost, menu?.ready == true, let host = currentHost(owner, in: model),
              host.work.workspaces.filter({ $0.workspaceID == workspace.id }).map(\.state) == [.ready],
              host.work.projects.count(where: { $0.projectID == projectID }) == 1 else { return nil }
        let current = host.work.chats(ofWorkspace: workspace.id)
        let dots = current.map { PhoneRoot.dot(of: $0, facts: model.chatFacts, on: host) }
        let status = AgentDot.of(workspace: dots)
        guard PhoneAgentState(status) == workspace.state, current.count == chats.count else { return nil }
        let candidates = current.indices.compactMap { dots[$0] == status ? current[$0] : nil }
        guard let first = candidates.first else { return nil }
        let watched = model.chatRecordID == recordID ? model.chat?.chatID : nil
        let target = candidates.first(where: { $0.chatID == watched }) ?? first
        guard chats.filter({ $0.id == target.chatID }).map(\.state) == [workspace.state],
              host.work.chats.count(where: { $0.chatID == target.chatID }) == 1,
              containsChat(target.chatID, on: model.hosts) else { return nil }
        return target.chatID
    }

    /// A result may still be under the finger when a replacement snapshot arrives.
    @MainActor func containsChat(_ id: String, on hosts: [PhoneHost]) -> Bool {
        guard !id.isEmpty, let target = chats.first(where: { $0.id == id }),
              let host = hosts.first(where: { $0.id == recordID }),
              let space = host.work.workspaces.first(where: { $0.workspaceID == workspace.id }),
              space.createdMs == UInt64(exactly: workspace.created), space.projectID == projectID,
              PhoneRoot.isListed(space), !host.work.isChiefWorkspace(workspace.id),
              let chat = host.work.chats.first(where: { $0.chatID == id }),
              chat.workspaceID == workspace.id, chat.createdMs == target.createdMs
        else { return false }
        return (chat.title.isEmpty ? "New chat" : chat.title) == target.title
    }
}
