import BastionKit
import Foundation

struct PhoneDrawerSearchAction: Identifiable {
    enum Target {
        case talk
        case project(PhoneWorkspaceProject)
        case workspace(PhoneWorkspaceMenu.Action, PhoneDrawerRow)
    }

    struct ID: Hashable {
        let action: String
        let record: String
        let item: String
    }

    let id: ID
    let title: String
    private let branch: String
    fileprivate var context = ""
    let symbol: String
    let source: PhoneDrawerGroups
    let target: Target

    var detail: String { [source.machine, context, branch].filter { !$0.isEmpty }.joined(separator: " · ") }
    var spoken: String {
        if case .talk = target, !context.isEmpty { return "Action, \(context), \(source.machine)" }
        return "Action, \(title), \(detail)"
    }

    private init(
        _ action: String, _ item: String, _ title: String, _ symbol: String, _ source: PhoneDrawerGroups,
        _ target: Target, branch: String = ""
    ) {
        id = ID(action: action, record: source.recordID, item: item)
        self.title = title
        self.symbol = symbol
        self.source = source
        self.target = target
        self.branch = branch
    }

    static func find(
        _ terms: PhoneDrawerSearchTerms?, rows: [PhoneDrawerRow], hosts: [PhoneDrawerGroups],
        projects: [PhoneWorkspaceProject], talk: Bool
    ) -> [Self] {
        let available = Dictionary(grouping: hosts, by: \.recordID).compactMapValues { matches -> PhoneDrawerGroups? in
            guard matches.count == 1, let host = matches.first, host.current, host.connectionID != nil,
                host.hostID?.isEmpty == false, !host.recordID.isEmpty, !host.machine.isEmpty else { return nil }
            return host
        }
        var result: [Self] = []
        var tools: [Self] = []
        let byID = Dictionary(grouping: rows, by: \.id)
        for row in rows {
            guard let source = available[row.recordID], row.fromSyncedHost, let menu = row.menu, menu.ready,
                !row.workspace.id.isEmpty, !row.projectID.isEmpty, !row.workspace.name.isEmpty, byID[row.id]?.count == 1
            else { continue }
            let name = row.workspace.name
            func item(_ code: String, _ title: String, _ symbol: String, _ action: PhoneWorkspaceMenu.Action) -> Self {
                Self(code, row.workspace.id, title, symbol, source, .workspace(action, row), branch: row.workspace.branch)
            }
            switch row.stageAction?.stage {
            case .readyForPr:
                result.append(item("create", "Create PR for \(name)", "arrow.triangle.pull", .ship))
            case .inReview:
                if let number = menu.pull {
                    result.append(item("view", "View PR #\(number) of \(name)", "arrow.triangle.pull", .ship))
                }
            case .readyToMerge:
                result.append(item("merge", "Merge \(name)", "arrow.triangle.merge", .ship))
            default: break
            }
            guard terms != nil else { continue }
            if menu.terminalID != nil {
                tools.append(item("terminal", "Open terminal of \(name)", "apple.terminal", .terminal))
            }
            if row.chats.contains(where: { $0.unread != nil }) {
                tools.append(item("read", "Mark \(name) as read", "envelope.open", .read))
            }
            if row.stage == .merged, row.archive != nil {
                tools.append(item("archive", "Archive \(name)", "archivebox", .archive))
            }
        }
        if talk, let owner = hosts.first, let source = available[owner.recordID] {
            result.append(Self("talk", "", "Talk", "waveform", source, .talk))
        }
        for project in projects {
            let name = project.choice.name
            guard let source = available[project.id.recordID], !name.isEmpty else { continue }
            result.append(Self("new", project.id.projectID, "New workspace in \(name)…", "square.and.pencil", source, .project(project)))
        }
        // A Mac name alone should find Machines, not every action on that Mac.
        let matches = terms?.matches(result + tools, title: \.title, detail: \.detail, requireTitleWord: true) ?? result
        // Do not guess which of two identically labelled targets the owner intended.
        let labels = Dictionary(grouping: matches, by: \.spoken)
        return matches.filter { labels[$0.spoken]?.count == 1 }
    }

    /// Ages can advance while a result is visible. The pairing and the offered action must not change.
    func stillOffers(_ shown: Self) -> Bool {
        guard id == shown.id, source == shown.source, title == shown.title,
              branch.utf8.elementsEqual(shown.branch.utf8), context == shown.context else { return false }
        switch (target, shown.target) {
        case (.talk, .talk): return true
        case (.project(let selected), .project(let previous)): return selected == previous
        case (.workspace(_, let row), .workspace(let action, let previous)):
            guard row.projectID == previous.projectID, row.workspace.created == previous.workspace.created,
                row.stage == previous.stage, row.menu == previous.menu, row.archive == previous.archive else { return false }
            if case .read = action {
                return previous.chats.contains { chat in
                    chat.unread != nil && row.chats.contains { $0.id == chat.id && $0.unread == chat.unread }
                }
            }
            return true
        default: return false
        }
    }
}

@MainActor
struct PhoneDrawerActionSearch {
    let model: PhoneModel
    let talkReady: @MainActor () -> Bool
    let start: @MainActor (PhoneWorkspaceProject) -> Void

    func find(_ query: String, in values: PhoneDrawerValues) -> [PhoneDrawerSearchAction] {
        guard let terms = PhoneDrawerSearchTerms(query) else { return [] }
        return available(terms, in: values)
    }

    func suggestions(in values: PhoneDrawerValues) -> [PhoneDrawerSearchAction] {
        available(nil, in: values).filter { result in
            switch result.target {
            case .workspace(.ship, let row): row.stage == .readyForPr || row.stage == .readyToMerge
            case .talk, .project: true
            case .workspace: false
            }
        }
    }

    private func available(_ terms: PhoneDrawerSearchTerms?, in values: PhoneDrawerValues) -> [PhoneDrawerSearchAction] {
        var projects = PhoneRoot.projects(of: model.hosts).compactMap { PhoneWorkspaceProject($0, model: model) }
        if terms == nil {
            if case .workspace(let record, let id, _) = values.place {
                let rows = values.rows.filter { $0.recordID == record && $0.workspace.id == id && $0.fromSyncedHost }
                projects = projects.filter { rows.count == 1 && $0.id.recordID == record && $0.id.projectID == rows.first?.projectID }
            }
            if projects.count != 1 { projects = [] }
        }
        let matches = PhoneDrawerSearchAction.find(
            terms, rows: values.rows, hosts: values.groupHosts, projects: projects, talk: !values.talking && talkReady())
        guard !matches.isEmpty else { return [] }
        // Counts and review numbers must not turn ambiguous labels into different destinations.
        let current = PhoneDrawerGroups.live(model)
        return matches.map { match in
            var result = match
            if match.source.epoch != nil, current.contains(match.source),
               current.count(where: { $0.hostID == match.source.hostID }) == 1 {
                result.context = context(for: match, in: current)
            }
            return result
        }
    }

    private func context(for match: PhoneDrawerSearchAction, in hosts: [PhoneDrawerGroups]) -> String {
        switch match.target {
        case .talk:
            return hosts.first == match.source ? "Starts a talk with your voice agent" : ""
        case .project(let selection):
            return GitHubOrigin.repository(selection.project.originURL) ?? ""
        case .workspace(.archive, let row):
            guard row.stage == .merged, let target = row.archive,
                  let host = row.currentHost(match.source, in: model),
                  PhoneChangesEntry.available(target.id, on: [host]),
                  let space = host.work.workspaces.first(where: { $0.workspaceID == row.workspace.id }),
                  PhoneArchiveTarget(space, on: host) == target, space.branch.utf8.elementsEqual(row.workspace.branch.utf8),
                  let progress = host.work.progress[space.workspaceID], progress.workspaceID == space.workspaceID,
                  progress.stage == .merged, progress.left.count(where: { $0.id == "merge" }) <= 1 else { return "" }
            let watched = model.gitWatchers[target.id] == nil ? nil : model.gits[target.id]
            guard watched?.ended == nil else { return "" }
            return PhoneRoot.checkedStage(progress, branch: space.branch, running: false, git: watched?.state) ?? ""
        case .workspace(.ship, let row):
            guard let action = row.stageAction, let host = row.currentHost(match.source, in: model) else { return "" }
            if action.stage == .inReview {
                guard let review = PhoneHomeReview(row, in: hosts), review.checksPending, review.sheet(on: host) != nil
                else { return "" }
                return action.subtitle(pending: true)
            }
            guard NeedsYouShipping.current(row, model: model, stage: action.stage) != nil else { return "" }
            if action.stage == .readyToMerge, let number = row.review?.number { return "PR #\(number)" }
            return action.stage == .readyForPr ? row.menu?.changes ?? "" : ""
        default: return ""
        }
    }

    func open(
        _ result: PhoneDrawerSearchAction, query: String, term: String, actions: PhoneDrawerActions,
        suggestedAt: PhoneDrawerPlace? = nil, dismissSearch: () -> Void
    ) {
        guard query.trimmingCharacters(in: .whitespacesAndNewlines) == term, actions.canOpenPlaces() else { return }
        let current = PhoneDrawerValues(
            rows: PhoneRoot.drawerRows(hosts: model.hosts, facts: model.chatFacts, now: Date()),
            place: suggestedAt ?? .dashboard, groupHosts: PhoneDrawerGroups.live(model))
        let candidates = suggestedAt != nil && term.isEmpty ? suggestions(in: current) : find(term, in: current)
        guard candidates.contains(where: { $0.stillOffers(result) }) else { return }
        dismissSearch()
        switch result.target {
        case .talk: actions.talk()
        case .project(let project): start(project)
        case .workspace(let action, let row): actions.workspaceAction(action, row, result.source)
        }
    }
}
