import SwiftUI

extension WorkspaceUsageTurnsReader {
    func retainSelection(in members: [WorkspaceUsageBranches.Member]) {
        if let selection, !members.contains(where: { selection.matches($0.task) }) { close() }
    }
}

/// Organize already verified tasks without making an unresolved link hide a chat.
struct WorkspaceUsageBranches {
    struct Member: Identifiable {
        let task: WorkspaceUsageTask
        let root: String
        let parentTitle: String?
        let model: String?
        let descendants: Int
        var id: String { task.id }
    }

    struct Link: Equatable {
        let request: AgentTurnReport.Request
        let parent: String
    }

    let links: [Link]
    let members: [Member]
    let initiallyFolded: Set<String>

    init(rows: [WorkspaceUsageTask], chats: [BNChat]) {
        // The row builder rejects duplicate chat IDs across the whole Mac.
        let records = Dictionary(grouping: chats, by: \.chatID)
        let tasks = Dictionary(grouping: rows, by: \.id)
        var children = [String: [WorkspaceUsageTask]]()
        var queue = [WorkspaceUsageTask]()
        var roots = [String: String]()
        var links = [Link]()
        for row in rows {
            guard let chat = records[row.id]?.first, records[row.id]?.count == 1 else { continue }
            let parent = chat.parentChatID
            links.append(Link(request: row.request, parent: parent))
            if parent.isEmpty {
                roots[row.id] = row.id
                queue.append(row)
            } else if BastionID.isValid(parent), let lead = tasks[parent]?.first,
                      lead.request.createdMs <= row.request.createdMs {
                children[parent, default: []].append(row)
            }
        }
        // Only components reached from a genuine root have a verified lineage.
        // This leaves cycles, missing parents and their descendants independent.
        var index = 0
        while index < queue.count {
            let row = queue[index]
            index += 1
            for child in children[row.id] ?? [] where roots[child.id] == nil {
                roots[child.id] = roots[row.id]
                queue.append(child)
            }
        }
        let families = Dictionary(grouping: rows, by: { roots[$0.id] ?? $0.id })
        var members = [Member]()
        var groups = [String]()
        for row in rows where (roots[row.id] ?? row.id) == row.id {
            let family = families[row.id] ?? [row]
            if family.count > 1 { groups.append(row.id) }
            func append(_ task: WorkspaceUsageTask) {
                let record = records[task.id]?.first
                let child = task.id != row.id
                let parent = child ? record.flatMap { tasks[$0.parentChatID]?.first?.title } : nil
                let model = record.flatMap { UsageRowValue.displayableModel($0.model) ? $0.model : nil }
                members.append(Member(task: task, root: row.id, parentTitle: parent, model: model,
                                      descendants: child ? 0 : family.count - 1))
            }
            append(row)
            for child in family where child.id != row.id { append(child) }
        }
        self.members = members
        self.links = links
        // Match the first two expanded families in the Usage waterfall.
        initiallyFolded = Set(groups.dropFirst(2))
    }

    func visible(folded: Set<String>) -> [Member] {
        members.filter { $0.root == $0.id || !folded.contains($0.root) }
    }

    /// The report walks breadth first, while the rows are ordered by creation time.
    func matches(_ request: AgentBranchReport.Request) -> Bool {
        let ids = Set(members.lazy.filter { $0.root == request.rootID }.map(\.id))
        return ids.count > 1 && ids.count == request.chatIDs.count && links.allSatisfy {
            !ids.contains($0.request.chatID) || request.contains($0.request, parent: $0.parent)
        }
    }

    enum Move: Equatable {
        case focus(String)
        case fold(String, Bool)
    }

    func move(_ key: KeyEquivalent, from id: String, folded: Set<String>) -> Move? {
        let rows = visible(folded: folded)
        guard let index = rows.firstIndex(where: { $0.id == id }) else { return nil }
        let row = rows[index]
        switch key {
        case .upArrow where index > 0: return .focus(rows[index - 1].id)
        case .downArrow where index + 1 < rows.count: return .focus(rows[index + 1].id)
        case .leftArrow where row.root != id: return .focus(row.root)
        case .leftArrow where row.descendants > 0 && !folded.contains(id): return .fold(id, true)
        case .rightArrow where row.descendants > 0 && folded.contains(id): return .fold(id, false)
        case .rightArrow where row.descendants > 0: return .focus(rows[index + 1].id)
        default: return nil
        }
    }
}
