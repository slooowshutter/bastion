import AppKit
import BastionKit

/// The command palette uses only the public fields of already listed rows.
/// Nothing in a result needs a chat session, idea body, transcript or post JSON.
enum PaletteContentKind: String {
    case chat = "Chat", idea = "Idea", post = "Bookmark", workspace = "Workspace"

    var symbol: String {
        switch self {
        case .chat: "bubble.left"
        case .idea: "lightbulb"
        case .post: "bookmark"
        case .workspace: "folder"
        }
    }

    var group: String {
        switch self {
        case .chat: "Chats"
        case .idea, .post: "Ideas"
        case .workspace: "Workspaces"
        }
    }
}

/// A reconnect can replace a workspace even when the connection object stays the same.
enum PaletteWorkspaceSource: Equatable {
    case fixture(registration: Int)
    case live(app: ObjectIdentifier, registration: Int, machine: LiveMachineTarget, generation: Int, epoch: UInt32)

    @MainActor init?(_ id: String, in owner: DockWindowController) {
        guard let model = owner.dashboard?.model else { return nil }
        if model.isFixture {
            self = .fixture(registration: model.appGeneration)
            return
        }
        guard let app = model.registeredApp(), (app.host as? DockAppHost)?.controller === owner,
              app.work === owner.work, app.chat === owner.chat, let machine = LiveMachineTarget.resolve(id, in: app),
              let generation = app.dashboardGeneration(id), let epoch = app.hosts[id]?.state.epoch else { return nil }
        self = .live(app: ObjectIdentifier(app), registration: model.appGeneration, machine: machine, generation: generation, epoch: epoch)
    }
}

private struct PaletteContent: Equatable {
    struct Chat: Equatable {
        let source: PaletteWorkspaceSource
        let workspace: BNWorkspace
        let projectCreated: UInt64?
        let organization: String?
        let chatCreated: UInt64
        let agent: String
        let parent: String
        let session: String
        // Search trims and escapes the label. Two byte-distinct titles can look identical.
        let rawTitle: Data
    }

    enum Target: Equatable {
        case chat(Chat)
        case idea(PaletteWorkspaceSource, created: Int64, edited: Int64)
        case post(PaletteWorkspaceSource, saved: Int64, sequence: Int64)
        case workspace(PaletteWorkspaceSource, projectCreated: UInt64, workspace: BNWorkspace)

        var kind: PaletteContentKind {
            switch self {
            case .chat: .chat
            case .idea: .idea
            case .post: .post
            case .workspace: .workspace
            }
        }
    }

    let target: Target
    let id: DashboardRowKey
    let connection: ObjectIdentifier?
    let machine: String
    let title: String
    let detail: String
    struct Recent: Equatable {
        let workspace: DashboardRowKey
        let sibling: Bool
        let touched: UInt64
    }
    var recent: Recent?

    // Swift String equality folds canonically equivalent spellings. Preserve
    // the exact ID and display text that were offered without keeping a body.
    func matches(_ expected: Self) -> Bool {
        guard self == expected else { return false }
        guard target.kind == .idea || target.kind == .post else { return true }
        return id.hostID.utf8.elementsEqual(expected.id.hostID.utf8) && id.id.utf8.elementsEqual(expected.id.id.utf8)
            && title.utf8.elementsEqual(expected.title.utf8) && detail.utf8.elementsEqual(expected.detail.utf8)
            && machine.utf8.elementsEqual(expected.machine.utf8)
    }

    func match(_ words: [[String]]) -> PaletteMatch.Match? {
        let name = PaletteMatch.letters(title)
        if let match = PaletteMatch.fuzzy(words, name) { return match }
        guard target.kind != .chat, !detail.isEmpty else { return nil }
        // A short file abbreviation must not pick up unrelated initials
        // spanning an idea's title and a long summary.
        let text = title + " " + detail
        guard words.allSatisfy({ text.localizedCaseInsensitiveContains($0.joined()) }) else { return nil }
        return PaletteMatch.fuzzy(words, PaletteMatch.letters(text))
    }
}

extension PaletteController {
    /// Preserve the file ranking and the independent New idea button. No
    /// ordinary file or command query can enter the Suggested and recent step.
    func addingContent(to files: (items: [PaletteItem], note: String?), query: String) -> (items: [PaletteItem], note: String?) {
        guard step.isRoot, let first = query.first, !">:@?".contains(first), files.items.count < Self.fileLimit,
              let owner, let card else { return files }
        let words = Self.words(query)
        let matches = loadedContent(in: owner).enumerated().compactMap { offset, content in
            content.match(words).map { (content, $0, offset) }
        }.sorted { a, b in
            if (a.0.target.kind == .workspace) != (b.0.target.kind == .workspace) { return b.0.target.kind == .workspace }
            let left = a.0.target.kind == .chat
            let right = b.0.target.kind == .chat
            if left != right { return left }
            if a.1.score != b.1.score { return a.1.score > b.1.score }
            return a.2 < b.2
        }
        guard !matches.isEmpty else { return files }

        var rows = files.items
        for index in rows.indices { rows[index].group = "Files" }
        return (contentRows(after: rows, matches: matches, owner: owner, card: card), nil)
    }

    func recentItems(
        after reviews: [PaletteItem], query: String, current: @escaping @MainActor () -> Bool
    ) -> [PaletteItem] {
        guard let owner, let card, reviews.count < Self.fileLimit else { return reviews }
        let words = Self.words(query)
        let matches = loadedContent(in: owner, recent: true).enumerated().compactMap { offset, content in
            let label = [content.title, content.detail, content.machine].joined(separator: " ")
            return PaletteMatch.fuzzy(words, PaletteMatch.letters(label)).map { (content, $0, offset) }
        }
        return contentRows(after: reviews, matches: matches, owner: owner, card: card, suggested: current)
    }

    private func contentRows(
        after initial: [PaletteItem], matches: [(PaletteContent, PaletteMatch.Match, Int)],
        owner: DockWindowController, card: PaletteCardView, suggested: (@MainActor () -> Bool)? = nil
    ) -> [PaletteItem] {
        var rows = initial
        let selection = owner.work?.selected
        let created = selection?.workspace.createdMs
        let originProject = selection?.workspace.projectID
        let projectCreated = selection?.project?.createdMs
        let origin = selection.map { DashboardRowKey(hostID: $0.hostID, id: $0.workspace.workspaceID) }
        let reviewKey = owner.review?.key
        let home = owner.home.isOn
        let chief = owner.chief.isOn
        let shown = owner.chat?.shown
        let selectedHost = owner.work?.currentHostID
        let selectedSource = selection.flatMap { PaletteWorkspaceSource($0.hostID, in: owner) }
        let sidebar = (owner.workShell?.view.list as? WorkPanelView)?.sidebar
        let currentSource = selectedHost.flatMap { PaletteWorkspaceSource($0, in: owner) }
        let placement = owner.dashboard?.placement
        let sameVisit: @MainActor () -> Bool = { [weak self, weak owner, weak work = owner.work, weak chat = owner.chat,
            weak dashboard = owner.dashboard, weak window = owner.window, weak sidebar, visit = sidebar?.workspaceVisit,
            generation = rowGeneration] in
            guard let self, let owner, let window, owner.window === window, window.contentView === owner.root,
                  !window.isMiniaturized, !owner.root.hasSheet, window.attachedSheet == nil, NSApp.modalWindow == nil,
                  self.owner === owner, owner.palette === self, self.rowGeneration == generation,
                  owner.work === work, owner.chat === chat, owner.dashboard === dashboard,
                  owner.home.isOn == home, owner.chief.isOn == chief, owner.review?.key == reviewKey,
                  work?.selected == selection, work?.currentHostID == selectedHost, chat?.shown == shown,
                  (owner.workShell?.view.list as? WorkPanelView)?.sidebar === sidebar, sidebar?.workspaceVisit == visit
            else { return false }
            return suggested?() != false && dashboard?.placement == placement
                && selection.flatMap { PaletteWorkspaceSource($0.hostID, in: owner) } == selectedSource
                && selectedHost.flatMap { PaletteWorkspaceSource($0, in: owner) } == currentSource
        }
        for (result, match, _) in matches.prefix(Self.fileLimit - rows.count) {
            let index = rows.count
            let key = "result:\(rowGeneration):\(index)"
            let kind = result.target.kind
            let end = result.title.count
            let current: @MainActor () -> Bool = { [weak self, weak owner, weak card, weak work = owner.work, weak chat = owner.chat,
                weak dashboard = owner.dashboard, generation = rowGeneration] in
                guard let self, let owner, let card, let window = card.window, owner.window === window,
                      self.owner === owner, owner.palette === self, self.card === card, self.rowGeneration == generation,
                      self.step.isRoot == (suggested == nil), card.field.stringValue.utf8.elementsEqual(self.text.utf8), card.field.isEnabled,
                      !owner.root.hasSheet, window.attachedSheet == nil, NSApp.modalWindow == nil,
                      !card.list.isHiddenOrHasHiddenAncestor, owner.work === work, owner.chat === chat, owner.dashboard === dashboard,
                      owner.home.isOn == home, owner.chief.isOn == chief, owner.review?.key == reviewKey,
                      owner.work?.selected?.workspace.createdMs == created,
                      owner.work?.selected.map({ DashboardRowKey(hostID: $0.hostID, id: $0.workspace.workspaceID) }) == origin,
                      self.items.indices.contains(index), self.items[index].key == key else { return false }
                guard kind == .workspace || sameVisit(),
                      owner.work?.selected?.workspace.projectID == originProject,
                      owner.work?.selected?.project?.createdMs == projectCreated,
                      !card.field.isHiddenOrHasHiddenAncestor, !card.scroll.visibleRect.isEmpty, !PageCover.isCovered(card.scroll),
                      let responder = window.firstResponder,
                      (responder as? NSTextView)?.delegate === card.field || (responder as? NSView)?.isDescendant(of: card) == true
                else { return false }
                return self.loadedContent(in: owner, recent: suggested != nil).contains { $0.matches(result) }
            }
            rows.append(PaletteItem(
                key: key, label: result.title, hits: match.hits.filter { $0 < end },
                detail: result.detail.isEmpty ? nil : result.detail,
                detailHits: match.hits.filter { $0 > end && $0 <= end + result.detail.count }.map { $0 - end - 1 },
                group: suggested == nil ? kind.group : "Recent",
                glyph: .content(result.recent?.sibling == false ? .workspace : kind), aside: .text(result.machine),
                run: { [weak self, weak owner] in
                    guard let self, let owner, self.selected == index, let list = self.card?.list else { return }
                    owner.root.layoutSubtreeIfNeeded()
                    guard self.selected == index, current(), let rect = list.rect(ofRow: index), list.visibleRect.intersects(rect) else { return }
                    self.close()
                    // Restoring the previous responder can switch chats or reconnect the Mac.
                    if kind != .workspace {
                        guard sameVisit(), self.loadedContent(in: owner, recent: suggested != nil).contains(where: { $0.matches(result) })
                        else { return }
                    }
                    self.openContent(result, in: owner)
                }, contentAvailable: current))
        }
        return rows
    }

    private func loadedContent(in owner: DockWindowController, recent: Bool = false) -> [PaletteContent] {
        guard let work = owner.work else { return [] }
        let hosts = work.hosts()
        let names = Self.machineLabels(hosts.map { ($0.chip.id, $0.chip.name) }, local: [])
        let byID = Dictionary(grouping: hosts, by: \.chip.id)
        let chatHosts = Dictionary(grouping: owner.chat?.currentHosts() ?? [], by: \.chip.id)
        let ideas = recent ? nil : owner.dashboard.map { DashboardIdeas.of($0.model) }
        let app = recent ? owner.dashboard?.model.registeredApp() : nil
        let targets = app.map { DashboardAgentTarget.targets(hosts, chat: $0.chat, fixture: false) } ?? [:]
        let selected = recent ? work.selected : nil
        let end = recent ? owner.dashboard?.model.clock().timeIntervalSince1970 : nil
        let fixture = owner.dashboard?.model.isFixture == true
        let commands = ideas?.commands
        let cut = ideas?.x?.cutMs
        let dashboardHosts = Dictionary(grouping: commands?.hosts() ?? [], by: \.chip.id)
        var results: [PaletteContent] = []
        for host in hosts {
            let id = host.chip.id
            guard !id.isEmpty, byID[id]?.count == 1, let name = names[id], !name.isEmpty, work.isConnected(id) else { continue }
            let live = app?.hosts[id]
            if recent {
                guard let live, live.work == host.work, live.record.name == host.chip.name else { continue }
            }
            let link = work.connection(id)
            // Scripted fixtures have no transport. For a paired Mac, absence
            // of both a cached identity and a current link is never a match.
            guard fixture || link != nil else { continue }
            let machine = PairSheetModel.shown(name)
            let spaces = Dictionary(grouping: host.work.workspaces, by: \.workspaceID)
            let source = PaletteWorkspaceSource(id, in: owner)
            let projects = Dictionary(grouping: host.work.projects, by: \.projectID)
            if !recent, let source {
                for space in host.work.workspaces where space.state == .ready {
                    let ws = space.workspaceID
                    guard !ws.isEmpty, spaces[ws]?.count == 1, !host.work.isChiefWorkspace(ws), !space.projectID.isEmpty,
                          let matches = projects[space.projectID], matches.count == 1, let project = matches.first,
                          !project.chief, project.projectID.utf8.elementsEqual(space.projectID.utf8) else { continue }
                    let title = WorkspaceHeader.title(space).trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !title.isEmpty else { continue }
                    results.append(PaletteContent(
                        target: .workspace(source, projectCreated: project.createdMs, workspace: space),
                        id: DashboardRowKey(hostID: id, id: ws), connection: link.map(ObjectIdentifier.init), machine: machine,
                        title: PairSheetModel.shown(title), detail: PairSheetModel.shown(space.branch)))
                }
            }
            if let source, let chat = owner.chat, chat.isReady(id), chat.connection(id) === link,
               let listed = chatHosts[id], listed.count == 1, let current = listed.first,
               current.chip == host.chip, current.work == host.work {
                let chats = Dictionary(grouping: host.work.chats, by: \.workspaceID)
                let byChat = Dictionary(grouping: current.work.chats, by: \.chatID)
                let connection = link.map(ObjectIdentifier.init)
                for space in host.work.workspaces where space.state == .ready {
                    let ws = space.workspaceID
                    guard !ws.isEmpty, spaces[ws]?.count == 1, !host.work.isChiefWorkspace(ws),
                          space.archivedMs == 0, space.moveID.isEmpty, space.movedMs == 0, space.movedToHostID.isEmpty,
                          let records = chats[ws], recent || records.count > 1 else { continue }
                    let matches = projects[space.projectID]
                    let project = matches?.first
                    // A3518's scripted chat list predates project records.
                    if !fixture || !space.projectID.isEmpty || !projects.isEmpty {
                        guard !space.projectID.isEmpty, matches?.count == 1, let project, !project.chief,
                              project.projectID.utf8.elementsEqual(space.projectID.utf8),
                              fixture || (project.createdMs > 0 && space.createdMs > 0) else { continue }
                    }
                    for record in records {
                        let title = record.title.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !title.isEmpty, !record.chatID.isEmpty, record.workspaceID.utf8.elementsEqual(ws.utf8),
                              fixture || record.createdMs > 0, let rows = byChat[record.chatID], rows.count == 1,
                              let row = rows.first, row.chatID.utf8.elementsEqual(record.chatID.utf8),
                              row.title.utf8.elementsEqual(record.title.utf8) else { continue }
                        let target = PaletteContent.Chat(
                            source: source, workspace: space, projectCreated: project?.createdMs, organization: project?.organizationID,
                            chatCreated: record.createdMs, agent: record.agent, parent: record.parentChatID,
                            session: record.nativeSessionID, rawTitle: Data(record.title.utf8))
                        let name = PairSheetModel.shown(WorkspaceHeader.title(space))
                        var activity: PaletteContent.Recent?
                        if recent {
                            guard let end, let offset = live?.verifiedClockOffset, offset.isFinite,
                                  let chatTarget = targets[record.chatID], chatTarget.matches(record),
                                  chatTarget.shown.hostID == id, chatTarget.connection == connection,
                                  !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                                  record.activeMs >= record.createdMs,
                                  let touched = UInt64(exactly: (Double(record.activeMs) - offset * 1000).rounded()),
                                  touched > 0, Double(touched) <= end * 1000 else { continue }
                            let sibling = selected?.hostID == id && selected?.workspace.workspaceID == ws
                            if sibling {
                                guard let shown = chat.shown, shown.hostID == id, shown.workspaceID == ws,
                                      shown.chatID != record.chatID, targets[shown.chatID]?.shown == shown else { continue }
                            }
                            activity = .init(workspace: DashboardRowKey(hostID: id, id: ws), sibling: sibling, touched: touched)
                        }
                        let chatTitle = PairSheetModel.shown(title)
                        results.append(PaletteContent(
                            target: .chat(target),
                            id: DashboardRowKey(hostID: id, id: record.chatID), connection: connection, machine: machine,
                            title: activity?.sibling == false ? name : chatTitle, detail: activity?.sibling == false ? chatTitle : name,
                            recent: activity))
                    }
                }
            }
            guard let source, let commands, let ideas, ideas.newIdea == nil, commands.isReady(id),
                  let hosts = dashboardHosts[id], hosts.count == 1, let chip = hosts.first?.chip,
                  chip == host.chip, chip.id.utf8.elementsEqual(id.utf8) else { continue }
            let connection = commands.connectionID(id)
            guard fixture || connection == link.map(ObjectIdentifier.init) else { continue }
            if let listed = ideas.lists.lists[id], ideas.loadedConnections[id] == connection {
                let grouped = Dictionary(grouping: listed, by: \.ideaID)
                for idea in listed where !idea.ideaID.isEmpty && grouped[idea.ideaID]?.count == 1 {
                    let key = DashboardRowKey(hostID: id, id: idea.ideaID)
                    results.append(PaletteContent(
                        target: .idea(source, created: idea.createdMs, edited: idea.editedMs),
                        id: key, connection: connection, machine: machine,
                        title: DashboardIdeaRow(id: key, idea: idea).title, detail: PairSheetModel.shown(idea.summary)))
                }
            }
            guard let x = ideas.x, let page = x.hosts[id], page.filter == x.filter else { continue }
            let grouped = Dictionary(grouping: page.rows, by: \.id)
            for row in DashboardX.inXOrder(page.rows) where grouped[row.id]?.count == 1 {
                guard row.loadedConnection == connection, cut.map({ row.savedMs >= $0 }) ?? true,
                      !row.id.id.isEmpty, row.id.hostID.utf8.elementsEqual(id.utf8),
                      row.content.id.utf8.elementsEqual(row.id.id.utf8), row.post.postID.utf8.elementsEqual(row.id.id.utf8)
                else { continue }
                let first = DashboardXWords.shown(row.content.segments).prefix { !$0.isNewline }
                let line = first.trimmingCharacters(in: .whitespaces)
                let author = [row.content.authorName, row.content.username.isEmpty ? "" : "@\(row.content.username)"]
                    .filter { !$0.isEmpty }.joined(separator: " ")
                results.append(PaletteContent(
                    target: .post(source, saved: row.post.savedMs, sequence: row.post.seq),
                    id: row.id, connection: connection, machine: machine,
                    title: line.isEmpty ? "Saved post" : PairSheetModel.shown(line), detail: PairSheetModel.shown(author)))
            }
        }
        return recent ? Self.orderedRecent(results) : results
    }

    /// D5 shows the other chats of this workspace, then only the latest
    /// eligible chat of each of the three most recently active workspaces.
    private static func orderedRecent(_ contents: [PaletteContent]) -> [PaletteContent] {
        let sorted = contents.compactMap { row in row.recent.map { (row, $0) } }.sorted { lhs, rhs in
            let a = lhs.1, b = rhs.1
            if a.sibling != b.sibling { return a.sibling }
            if a.touched != b.touched { return a.touched > b.touched }
            if a.workspace.hostID != b.workspace.hostID { return a.workspace.hostID < b.workspace.hostID }
            if a.workspace.id != b.workspace.id { return a.workspace.id < b.workspace.id }
            return lhs.0.id.id < rhs.0.id.id
        }
        var seen = Set<DashboardRowKey>()
        let rows = sorted.filter { $0.1.sibling || seen.insert($0.1.workspace).inserted }.map { $0.0 }
        let labels = Dictionary(grouping: rows) { [$0.title, $0.detail, $0.machine] }
        let distinct = rows.filter { labels[[$0.title, $0.detail, $0.machine]]?.count == 1 }
        let siblings = distinct.prefix { $0.recent?.sibling == true }
        return Array(siblings) + Array(distinct.dropFirst(siblings.count).prefix(3))
    }

    private func openContent(_ result: PaletteContent, in owner: DockWindowController) {
        let key = result.id
        guard !isOpen, !owner.root.hasSheet, owner.window?.attachedSheet == nil else { return }
        if case .workspace = result.target {
            // Returning focus while the palette closes can change the workspace list.
            guard owner.palette === self, self.owner === owner, loadedContent(in: owner).contains(result) else { return }
            owner.home.leave()
            owner.work?.show(workspaceID: key.id, onHost: key.hostID)
        } else if case .chat(let target) = result.target {
            let agent = DashboardAgent(id: key.id, hostID: key.hostID, workspaceID: target.workspace.workspaceID,
                                       name: "", model: "", task: "", status: .idle)
            DashboardController.openChat(agent, in: owner)
        } else if let dashboard = owner.dashboard {
            let ideas = DashboardIdeas.of(dashboard.model)
            owner.chief.leave()
            if case .idea(_, let created, _) = result.target {
                if let cut = ideas.x?.cutMs, created < cut { ideas.show(kind: .ideas) }
                ideas.show(key)
            } else {
                ideas.showPost(key)
            }
            if owner.home.isOn { owner.home.show(page: .ideas) } else { owner.openDashboard(page: .ideas) }
        }
    }
}
