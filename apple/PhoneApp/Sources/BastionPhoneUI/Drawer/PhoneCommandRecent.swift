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

    @MainActor func open(at place: PhoneDrawerPlace, actions: PhoneDrawerActions, dismiss: () -> Void) {
        guard actions.canOpenPlaces(), let model = actions.searchActions?.model else { return }
        let now = Date()
        let live = PhoneDrawerValues(rows: PhoneRoot.drawerRows(hosts: model.hosts, facts: model.chatFacts, now: now),
                                     place: place, groupHosts: PhoneDrawerGroups.live(model))
        guard Self.list(in: live, at: now).contains(where: {
            $0.id == id && $0.row.id == row.id && $0.sibling == sibling
        }) else { return }
        row.openSelection(chat, source: source, actions: actions, dismiss: dismiss)
    }

    static func list(in values: PhoneDrawerValues, at now: Date) -> [Self] {
        let end = UInt64(exactly: (now.timeIntervalSince1970 * 1000).rounded(.down)) ?? 0
        let hosts = Dictionary(grouping: values.groupHosts, by: \.recordID)
        let rows = Dictionary(grouping: values.rows, by: \.id)
        let counts = values.chatCounts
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
            func unique(_ id: String) -> Bool {
                counts[PhoneChatRef(recordID: row.recordID, chatID: id)] == 1
            }
            if case .workspace(let record, let workspace, let current) = values.place,
               row.recordID == record, row.workspace.id == workspace {
                guard let current, unique(current), row.chats.contains(where: { $0.id == current }) else { continue }
                selected = current
            } else {
                selected = nil
            }
            let items = row.chats.compactMap { chat -> Self? in
                guard !chat.id.isEmpty, unique(chat.id), chat.id != selected,
                      chat.activeMs > 0, chat.activeMs <= end else { return nil }
                return Self(source: source, row: row, chat: chat, sibling: selected != nil)
            }
            if selected != nil { siblings.append(contentsOf: items) }
            else if let latest = items.min(by: newer) { workspaces.append(latest) }
        }
        return siblings.sorted(by: newer) + Array(workspaces.sorted(by: newer).prefix(3))
    }
}
