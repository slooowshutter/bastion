/// Keep only positions for this visit. A row’s title, controls and navigation
/// always come from the latest filtered tree.
struct PhoneAgentsOrder: Equatable {
    private var projects: [PhoneProject.ID] = []
    private var roots: [PhoneAgentsTreeRow.ID] = []

    func showing(_ matches: [PhoneAgentsFilter.Group], in rows: [PhoneDrawerRow])
        -> (groups: [PhoneAgentsFilter.Group], order: Self) {
        let sections = Dictionary(projects.enumerated().map { ($1, $0) }, uniquingKeysWith: min)
        let places = Dictionary(roots.enumerated().map { ($1, $0) }, uniquingKeysWith: min)
        var ranked: [(key: (Int, Int), group: PhoneAgentsFilter.Group)] = []
        for group in matches {
            let tree = group.agents
            // Each depth-zero row starts a complete, contiguous subtree.
            // Sorting the slices preserves the original order of all siblings.
            var families: [(key: (Int, Int), rows: ArraySlice<PhoneAgentsTreeRow>)] = []
            let starts = tree.indices.filter { tree[$0].depth == 0 }
            for (index, start) in starts.enumerated() {
                let end = index + 1 < starts.count ? starts[index + 1] : tree.endIndex
                let family = tree[start..<end]
                let urgency = family.lazy.map { $0.chat.displayState.rawValue }.min() ?? PhoneAgentState.idle.rawValue
                families.append(((places[tree[start].id] ?? roots.count, urgency), family))
            }
            var shown = group
            shown.agents = families.sorted { $0.key < $1.key }.flatMap { $0.rows }
            let urgency = families.lazy.map { $0.key.1 }.min() ?? PhoneAgentState.idle.rawValue
            ranked.append(((sections[group.id] ?? projects.count, urgency), shown))
        }
        let groups = ranked.sorted { $0.key < $1.key }.map { $0.group }

        // Filters can temporarily hide entire projects or promote children
        // to roots. Forget a position only if the underlying row went away.
        var liveSections = Set<PhoneProject.ID>()
        var liveChats = Set<PhoneAgentsTreeRow.ID>()
        for row in rows where !row.chats.isEmpty {
            let project = PhoneProject(recordID: row.recordID, projectID: row.projectID, name: "", machine: row.workspace.machine)
            liveSections.insert(project.id)
            for chat in row.chats {
                liveChats.insert(.init(recordID: row.recordID, projectID: row.projectID, workspaceID: row.workspace.id, chatID: chat.id))
            }
        }
        var next = Self()
        next.projects = projects.filter(liveSections.contains)
        next.roots = roots.filter(liveChats.contains)
        for group in groups {
            if sections[group.id] == nil { next.projects.append(group.id) }
            for row in group.agents where row.depth == 0 && places[row.id] == nil {
                next.roots.append(row.id)
            }
        }
        return (groups, next)
    }
}
