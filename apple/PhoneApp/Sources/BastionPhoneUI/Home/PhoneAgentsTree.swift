/// A row in the flattened tree. SwiftUI and the fold buttons use the same
/// identity, even when two Macs have the same project, workspace and chats.
struct PhoneAgentsTreeRow: Identifiable {
    struct ID: Hashable {
        let recordID: String
        let projectID: String
        let workspaceID: String
        let chatID: String
    }

    let id: ID
    let workspace: PhoneDrawerRow
    let chat: PhoneDrawerChat
    let parent: PhoneDrawerChat?
    let depth: Int
    let childCount: Int
    let idleBranch: Bool
    var folded: Bool

    /// Resolve parents against the full workspace before filtering. Cut one
    /// edge per cycle, so even a component without a root can be reached.
    static func parents(in chats: [PhoneDrawerChat]) -> [String: PhoneDrawerChat] {
        let byID = Dictionary(chats.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var parents: [String: PhoneDrawerChat] = [:]
        for chat in byID.values where !chat.parentID.isEmpty {
            parents[chat.id] = byID[chat.parentID]
        }
        var checked = Set<String>()
        for chat in chats where !checked.contains(chat.id) {
            var path = Set<String>()
            var current = chat.id
            while !checked.contains(current), let parent = parents[current] {
                guard path.insert(current).inserted else {
                    parents[current] = nil
                    break
                }
                current = parent.id
            }
            checked.formUnion(path)
        }
        return parents
    }

    /// Keep the drawer's order among siblings. A hidden parent still has a
    /// link on its child, but cannot hide that child behind its fold.
    static func tree(in row: PhoneDrawerRow, matches: [PhoneDrawerChat], folded: [ID: Bool]) -> [Self] {
        let parents = parents(in: row.chats)
        let included = Set(matches.map(\.id))
        var children: [String: [PhoneDrawerChat]] = [:]
        var roots: [PhoneDrawerChat] = []
        for chat in matches {
            if let parent = parents[chat.id], included.contains(parent.id) {
                children[parent.id, default: []].append(chat)
            } else {
                roots.append(chat)
            }
        }
        // Walk up from each non-idle agent, stopping at an already marked
        // path. Each edge is followed at most once, even in a deep chain.
        var active = Set<String>()
        for chat in matches where chat.state != .idle {
            var current = chat.id
            while active.insert(current).inserted, let parent = parents[current] {
                current = parent.id
            }
        }
        var result: [Self] = []
        var stack = roots.reversed().map { ($0, 0) }
        while let (chat, depth) = stack.popLast() {
            let id = ID(recordID: row.recordID, projectID: row.projectID, workspaceID: row.workspace.id, chatID: chat.id)
            let next = children[chat.id] ?? []
            let closed = !next.isEmpty && folded[id] == true
            result.append(Self(
                id: id, workspace: row, chat: chat, parent: parents[chat.id],
                depth: depth, childCount: next.count, idleBranch: !active.contains(chat.id), folded: closed))
            if !closed {
                for child in next.reversed() { stack.append((child, depth + 1)) }
            }
        }
        return result
    }
}
