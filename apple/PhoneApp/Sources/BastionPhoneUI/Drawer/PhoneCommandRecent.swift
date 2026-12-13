import Foundation

/// A recent workspace opens the exact chat whose activity put it in this list.
struct PhoneCommandRecent: Identifiable {
    let source: PhoneDrawerGroups
    let row: PhoneDrawerRow
    let chat: PhoneDrawerChat
    let sibling: Bool

    var id: PhoneChatRef { PhoneChatRef(recordID: source.recordID, chatID: chat.id) }
    var title: String { sibling ? chat.title : row.workspace.name }
    var detail: String { source.machine + " · " + (sibling ? row.workspace.name : chat.title) }

    static func list(in values: PhoneDrawerValues, at now: Date) -> [Self] {
        let end = UInt64(exactly: (now.timeIntervalSince1970 * 1000).rounded(.down)) ?? 0
        let hosts = Dictionary(grouping: values.groupHosts, by: \.recordID)
        let rows = Dictionary(grouping: values.rows, by: \.id)
        var siblings: [Self] = []
        var workspaces: [Self] = []
        func newer(_ a: Self, _ b: Self) -> Bool {
            if a.chat.activeMs != b.chat.activeMs { return a.chat.activeMs > b.chat.activeMs }
            if a.row.id != b.row.id { return a.row.id < b.row.id }
            return a.chat.id < b.chat.id
        }
        for row in values.rows {
            guard row.fromSyncedHost, !row.recordID.isEmpty, !row.workspace.id.isEmpty, rows[row.id]?.count == 1,
                  let sources = hosts[row.recordID], sources.count == 1, let source = sources.first,
                  source.current, source.hostID?.isEmpty == false, source.connectionID != nil else { continue }
            let selected: String?
            if case .workspace(let record, let workspace, let current) = values.place,
               row.recordID == record, row.workspace.id == workspace {
                guard let current, row.chats.contains(where: { $0.id == current }) else { continue }
                selected = current
            } else {
                selected = nil
            }
            let chats = Dictionary(grouping: row.chats, by: \.id)
            let items = row.chats.compactMap { chat -> Self? in
                guard !chat.id.isEmpty, chats[chat.id]?.count == 1, chat.id != selected,
                      chat.activeMs > 0, chat.activeMs <= end else { return nil }
                return Self(source: source, row: row, chat: chat, sibling: selected != nil)
            }
            if selected != nil { siblings.append(contentsOf: items) }
            else if let latest = items.min(by: newer) { workspaces.append(latest) }
        }
        return siblings.sorted(by: newer) + Array(workspaces.sorted(by: newer).prefix(3))
    }
}
