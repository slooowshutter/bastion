import BastionKit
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
    private let values: PhoneDrawerValues

    @MainActor init(query: String, values: PhoneDrawerValues, actions: PhoneDrawerActions, grouping: PhoneDrawerGrouping) {
        term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        terms = PhoneDrawerSearchTerms(term)
        self.values = values
        var shown = values.rows
        if !term.isEmpty {
            chats = PhoneDrawerSearchChat.find(term, in: values)
            commands = actions.searchActions?.find(term, in: values) ?? []
            content = actions.searchIdeas(term)
            places = PhoneDrawerSearchPlace.find(term, in: values, loadedIdeas: content.loadedIdeas)
                .filter { actions.offers($0) }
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
        if let hit = chats.first {
            guard let source = hit.source else { return nil }
            return .workspace(hit.row, source, hit.chat)
        }
        let stage = stages.first { $0.id != .stage(.merged) || mergedExpanded }
        let grouped = pinned.first ?? groups.first?.rows.first ?? statuses.first?.rows.first
        if let row = stage?.rows.first ?? grouped {
            guard let source = values.selectionSource(row) else { return nil }
            return .workspace(row, source, nil)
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
        case (.place(let old), .place(let new)): return old.hosts == new.hosts && old.ideasVersion == new.ideasVersion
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
            actions.openPlace(place.id, query: query, term: term, source: place, dismissSearch: dismiss)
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

extension PhoneDrawerValues {
    func selectionSource(_ row: PhoneDrawerRow) -> PhoneDrawerGroups? {
        let hosts = groupHosts.filter { $0.recordID == row.recordID }
        guard row.fromSyncedHost, !row.recordID.isEmpty, !row.workspace.id.isEmpty, !row.projectID.isEmpty,
              rows.count(where: { $0.id == row.id }) == 1,
              hosts.count == 1, let source = hosts.first, source.hostID?.isEmpty == false,
              source.current, source.connectionID != nil else { return nil }
        let counts = chatCounts
        guard row.chats.allSatisfy({ !$0.id.isEmpty && counts[PhoneChatRef(recordID: row.recordID, chatID: $0.id)] == 1 })
        else { return nil }
        return source
    }
}

extension PhoneDrawerRow {
    @MainActor func openSelection(
        _ chat: PhoneDrawerChat?, source: PhoneDrawerGroups, actions: PhoneDrawerActions, dismiss: () -> Void
    ) {
        guard actions.canOpenPlaces(), fromSyncedHost, let model = actions.searchActions?.model,
              PhoneDrawerGroups.live(model).filter({ $0.recordID == recordID }) == [source],
              let host = currentHost(source, in: model), let space = host.work.workspaces.first(where: { $0.workspaceID == workspace.id }),
              host.work.workspaces.count(where: { $0.workspaceID == workspace.id }) == 1,
              space.workspaceID.utf8.elementsEqual(workspace.id.utf8), space.projectID.utf8.elementsEqual(projectID.utf8),
              space.label.utf8.elementsEqual(workspace.name.utf8), space.branch.utf8.elementsEqual(workspace.branch.utf8)
        else { return }
        if let chat {
            guard chats.filter({ $0.id == chat.id }) == [chat],
                  host.work.chats.count(where: { $0.chatID == chat.id }) == 1,
                  containsChat(chat.id, on: [host]) else { return }
        } else if menu?.ready == true {
            guard host.work.chats.count(where: { $0.workspaceID == workspace.id }) == chats.count else { return }
            if chats.count > 1 {
                guard chatForStatus(on: source, in: model) != nil else { return }
            } else if let only = chats.first, !containsChat(only.id, on: [host]) { return }
        }
        dismiss()
        actions.openWorkspace(self, chat?.id)
    }
}
