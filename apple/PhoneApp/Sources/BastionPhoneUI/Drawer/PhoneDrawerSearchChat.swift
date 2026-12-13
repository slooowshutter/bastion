import BastionKit
import Foundation

struct PhoneDrawerSearchChat: Identifiable {
    struct ID: Hashable {
        let row: String
        let chat: String
    }

    let row: PhoneDrawerRow
    let chat: PhoneDrawerChat
    let machine: String

    var id: ID { ID(row: row.id, chat: chat.id) }

    static func find(_ query: String, in values: PhoneDrawerValues) -> [Self] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return [] }
        var results: [Self] = []
        for row in values.rows where row.chats.count > 1 {
            let machine = values.groupHosts.first { $0.recordID == row.recordID }?.machine ?? row.workspace.machine.name
            for chat in row.chats where !chat.id.isEmpty && chat.title.localizedCaseInsensitiveContains(term) {
                results.append(Self(row: row, chat: chat, machine: machine))
            }
        }
        return results
    }
}

extension PhoneDrawerRow {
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
