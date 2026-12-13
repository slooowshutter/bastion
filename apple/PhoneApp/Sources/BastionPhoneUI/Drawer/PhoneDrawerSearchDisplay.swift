import SwiftUI

/// D5 limits the initial presentation, never the source of the search.
enum PhoneDrawerSearchGroup: String {
    case places, chats, workspaces, actions, ideas

    var limit: Int { self == .actions ? 5 : 4 }
    var label: String { self == .ideas ? "ideas and bookmarks" : rawValue }
}

extension PhoneDrawerSearchResults {
    func displaying(expanded: Set<PhoneDrawerSearchGroup>, mergedExpanded: Bool) -> Self {
        guard !term.isEmpty else { return self }
        var result = self
        var used: [PhoneDrawerSearchGroup: Int] = [:]
        var more = Set<PhoneDrawerSearchGroup>()
        func first<Item>(_ rows: [Item], in group: PhoneDrawerSearchGroup) -> [Item] {
            guard !expanded.contains(group) else { return rows }
            let available = group.limit - used[group, default: 0]
            used[group, default: 0] += min(rows.count, available)
            guard rows.count > available else { return rows }
            more.insert(group)
            return Array(rows.prefix(available))
        }

        result.places = first(places, in: .places)
        result.chats = first(chats, in: .chats)
        result.commands = first(commands, in: .actions)
        result.content.rows = first(content.rows, in: .ideas)
        // Pinned, stage and custom headings share one workspace allowance,
        // in the same order used by Return. A folded section consumes no rows.
        result.stages = stages.compactMap { section in
            if section.id == .stage(.merged) && !mergedExpanded { return section }
            let rows = first(section.rows, in: .workspaces)
            return rows.isEmpty ? nil : PhoneDrawerStageSection(id: section.id, rows: rows)
        }
        result.pinned = first(pinned, in: .workspaces)
        result.groups = groups.compactMap { section in
            let rows = first(section.rows, in: .workspaces)
            return rows.isEmpty ? nil : PhoneDrawerGroupSection(id: section.id, title: section.title, rows: rows)
        }
        result.statuses = statuses.compactMap { section in
            let rows = first(section.rows, in: .workspaces)
            return rows.isEmpty ? nil : (section.group, rows)
        }
        result.overflow = more
        return result
    }
}

private struct PhoneDrawerTermsKey: EnvironmentKey {
    static let defaultValue: PhoneDrawerSearchTerms? = nil
}

extension EnvironmentValues {
    var phoneDrawerTerms: PhoneDrawerSearchTerms? {
        get { self[PhoneDrawerTermsKey.self] }
        set { self[PhoneDrawerTermsKey.self] = newValue }
    }
}

struct PhoneDrawerMatch: View {
    let text: String
    @Environment(\.phoneDrawerTerms) private var terms

    static func highlighted(_ text: String, matching terms: PhoneDrawerSearchTerms) -> AttributedString {
        var result = AttributedString(text)
        for prefix in terms.prefixes(in: text) {
            if let range = Range(prefix, in: result) {
                result[range].foregroundColor = PhoneTheme.Color.accent
            }
        }
        return result
    }

    var body: some View {
        if let terms { Text(Self.highlighted(text, matching: terms)) }
        else { Text(verbatim: text) }
    }
}
