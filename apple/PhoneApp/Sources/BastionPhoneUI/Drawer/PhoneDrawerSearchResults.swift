import Foundation

/// The order used to draw the groups is also the order used by Return.
struct PhoneDrawerSearchResults {
    let term: String
    let terms: PhoneDrawerSearchTerms?
    var places: [PhoneDrawerSearchPlace] = []
    var chats: [PhoneDrawerSearchChat] = []
    var stages: [PhoneDrawerStageSection] = []
    var pinned: [PhoneDrawerRow] = []
    var groups: [PhoneDrawerGroupSection] = []
    var statuses: [(group: PhoneGroup, rows: [PhoneDrawerRow])] = []
    var commands: [PhoneDrawerSearchAction] = []
    var content = PhoneDrawerSearch()
    var overflow: Set<PhoneDrawerSearchGroup> = []
    private let hosts: [PhoneDrawerGroups]

    @MainActor init(query: String, values: PhoneDrawerValues, actions: PhoneDrawerActions, grouping: PhoneDrawerGrouping) {
        term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        terms = PhoneDrawerSearchTerms(term)
        hosts = values.groupHosts
        var shown = values.rows
        if !term.isEmpty {
            chats = PhoneDrawerSearchChat.find(term, in: values)
            commands = actions.searchActions?.find(term, in: values) ?? []
            content = actions.searchIdeas(term)
            places = PhoneDrawerSearchPlace.find(term, in: values, loadedIdeas: content.loadedIdeas)
            shown = values.rows.filter { row in
                guard let terms else { return false }
                let space = row.workspace
                return terms.matches([space.name, space.branch, space.detail].joined(separator: " "))
                    || row.chats.contains { terms.matches($0.title) }
            }
        }
        if grouping == .stages {
            stages = values.stages(shown)
        } else {
            pinned = shown.filter { values.pinned.contains($0.id) }
            if grouping == .groups && values.hasGroups {
                groups = values.grouped(shown)
            } else {
                for group in PhoneGroup.allCases {
                    let rows = shown.filter { !values.pinned.contains($0.id) && $0.group == group }
                    if !rows.isEmpty { statuses.append((group, rows)) }
                }
            }
        }
    }

    var empty: Bool {
        places.isEmpty && chats.isEmpty && stages.isEmpty && pinned.isEmpty && groups.isEmpty
            && statuses.isEmpty && commands.isEmpty && content.rows.isEmpty
    }

    /// An unsafe or unavailable top row never causes Return to run a different one.
    func first(mergedExpanded: Bool) -> PhoneDrawerSelection? {
        guard !term.isEmpty else { return nil }
        if let place = places.first { return .place(place) }
        let stage = stages.first { $0.id != .stage(.merged) || mergedExpanded }
        let grouped = pinned.first ?? groups.first?.rows.first ?? statuses.first?.rows.first
        if let row = chats.first?.row ?? stage?.rows.first ?? grouped {
            guard row.fromSyncedHost, let source = hosts.first(where: { $0.recordID == row.recordID }),
                  source.current, source.connectionID != nil else { return nil }
            return .workspace(row, source, chats.first?.chat)
        }
        if let action = commands.first {
            switch action.target {
            case .workspace(.ship, _), .project: return .command(action)
            case .talk, .workspace: return nil
            }
        }
        return content.rows.first.map(PhoneDrawerSelection.item)
    }
}

enum PhoneDrawerSelection {
    case place(PhoneDrawerSearchPlace)
    case workspace(PhoneDrawerRow, PhoneDrawerGroups, PhoneDrawerChat?)
    case command(PhoneDrawerSearchAction)
    case item(PhoneDrawerResult)

    enum Mark: Equatable {
        case place(PhoneDrawerSearchPlace.ID), chat(PhoneDrawerSearchChat.ID), workspace(String)
        case command(PhoneDrawerSearchAction.ID), item(String)
    }

    var mark: Mark {
        switch self {
        case .place(let place): .place(place.id)
        case .workspace(let row, _, let chat?): .chat(.init(row: row.id, chat: chat.id))
        case .workspace(let row, _, nil): .workspace(row.id)
        case .command(let command): .command(command.id)
        case .item(let item): .item(item.id)
        }
    }

    /// A snapshot can reorder or replace rows between the last keystroke and Return.
    func matches(_ current: Self?) -> Bool {
        guard let current, current.mark == mark else { return false }
        switch (self, current) {
        case (.place, .place): return true
        case (.command(let old), .command(let new)): return new.stillOffers(old)
        case (.item(let old), .item(let new)): return old == new
        case (.workspace(let row, let source, let chat), .workspace(let other, let host, let tab)):
            return source == host && row.projectID == other.projectID && row.workspace.created == other.workspace.created
                && row.workspace.branch == other.workspace.branch && row.workspace.name == other.workspace.name
                && chat?.createdMs == tab?.createdMs && chat?.title == tab?.title
        default: return false
        }
    }

    @MainActor func submit(
        current: Self?, query: String, term: String, actions: PhoneDrawerActions, dismiss: () -> Void
    ) {
        guard matches(current), !term.isEmpty, query.trimmingCharacters(in: .whitespacesAndNewlines) == term,
              actions.canOpenPlaces() else { return }
        switch self {
        case .place(let place):
            actions.openPlace(place.id, query: query, term: term, dismissSearch: dismiss)
        case .workspace(let row, let source, let chat):
            row.openSelection(chat, source: source, actions: actions, dismiss: dismiss)
        case .command(let action):
            switch action.target {
            case .workspace(.ship, _), .project:
                actions.searchActions?.open(action, query: query, term: term, actions: actions, dismissSearch: dismiss)
            case .talk, .workspace: return
            }
        case .item(let result):
            guard let ideas = actions.searchIdea?.store, result.route(in: ideas) != nil else { return }
            dismiss()
            actions.openResult(result)
        }
    }
}

extension PhoneDrawerRow {
    @MainActor func openSelection(
        _ chat: PhoneDrawerChat?, source: PhoneDrawerGroups, actions: PhoneDrawerActions, dismiss: () -> Void
    ) {
        guard let model = actions.searchActions?.model, let host = currentHost(source, in: model),
              host.work.workspaces.filter({ $0.workspaceID == workspace.id }).count == 1 else { return }
        if let chat {
            guard host.work.chats.filter({ $0.chatID == chat.id }).count == 1,
                  containsChat(chat.id, on: [host]) else { return }
        }
        dismiss()
        actions.openWorkspace(self, chat?.id)
    }
}
