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
private enum PaletteWorkspaceSource: Equatable {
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
    enum Target: Equatable {
        case chat(workspace: String, project: String, created: UInt64, chatCreated: UInt64)
        case idea(created: Int64, edited: Int64)
        case post(saved: Int64, sequence: Int64)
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
    /// secondary step or command, even after leading spaces, searches content.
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
        let selection = owner.work?.selected
        let created = selection?.workspace.createdMs
        let originProject = selection?.workspace.projectID
        let projectCreated = selection?.project?.createdMs
        let origin = selection.map { DashboardRowKey(hostID: $0.hostID, id: $0.workspace.workspaceID) }
        let reviewKey = owner.review?.key
        let home = owner.home.isOn
        let chief = owner.chief.isOn
        for (result, match, _) in matches.prefix(Self.fileLimit - rows.count) {
            let index = rows.count
            let key = "result:\(rowGeneration):\(index)"
            let kind = result.target.kind
            let end = result.title.count
            let current: @MainActor () -> Bool = { [weak self, weak owner, weak card, weak work = owner.work, weak chat = owner.chat,
                weak dashboard = owner.dashboard, generation = rowGeneration] in
                guard let self, let owner, let card, let window = card.window, owner.window === window,
                      self.owner === owner, owner.palette === self, self.card === card, self.rowGeneration == generation,
                      self.step.isRoot, card.field.stringValue.utf8.elementsEqual(self.text.utf8), card.field.isEnabled,
                      !owner.root.hasSheet, window.attachedSheet == nil, NSApp.modalWindow == nil,
                      !card.list.isHiddenOrHasHiddenAncestor, owner.work === work, owner.chat === chat, owner.dashboard === dashboard,
                      owner.home.isOn == home, owner.chief.isOn == chief, owner.review?.key == reviewKey,
                      owner.work?.selected?.workspace.createdMs == created,
                      owner.work?.selected.map({ DashboardRowKey(hostID: $0.hostID, id: $0.workspace.workspaceID) }) == origin,
                      self.items.indices.contains(index), self.items[index].key == key else { return false }
                if kind == .workspace {
                    guard owner.work?.selected?.workspace.projectID == originProject,
                          owner.work?.selected?.project?.createdMs == projectCreated,
                          !card.field.isHiddenOrHasHiddenAncestor, !card.scroll.visibleRect.isEmpty, !PageCover.isCovered(card.scroll),
                          let responder = window.firstResponder,
                          (responder as? NSTextView)?.delegate === card.field || (responder as? NSView)?.isDescendant(of: card) == true
                    else { return false }
                }
                guard self.loadedContent(in: owner).contains(result) else { return false }
                if case .chat(let workspace, _, _, let created) = result.target {
                    guard let store = chat?.workHost(result.id.hostID)?.work else { return false }
                    let chats = store.chats.filter { $0.chatID == result.id.id }
                    guard chats.count == 1, let record = chats.first, record.workspaceID == workspace,
                          record.createdMs == created, PairSheetModel.shown(record.title.trimmingCharacters(in: .whitespacesAndNewlines)) == result.title
                    else { return false }
                }
                return true
            }
            rows.append(PaletteItem(
                key: key, label: result.title, hits: match.hits.filter { $0 < end },
                detail: result.detail.isEmpty ? nil : result.detail, detailHits: match.hits.filter { $0 > end }.map { $0 - end - 1 },
                group: kind.group, glyph: .content(kind), aside: .text(result.machine),
                run: { [weak self, weak owner] in
                    guard let self, let owner, self.selected == index, current(), let list = self.card?.list else { return }
                    owner.root.layoutSubtreeIfNeeded()
                    guard let rect = list.rect(ofRow: index), list.visibleRect.intersects(rect) else { return }
                    self.close()
                    self.openContent(result, in: owner)
                }, contentAvailable: current))
        }
        return (rows, nil)
    }

    private func loadedContent(in owner: DockWindowController) -> [PaletteContent] {
        guard let work = owner.work else { return [] }
        let hosts = work.hosts()
        let names = Self.machineLabels(hosts.map { ($0.chip.id, $0.chip.name) }, local: [])
        let byID = Dictionary(grouping: hosts, by: \.chip.id)
        let ideas = owner.dashboard.map { DashboardIdeas.of($0.model) }
        let fixture = owner.dashboard?.model.isFixture == true
        let commands = ideas?.commands
        let cut = ideas?.x?.cutMs
        let dashboardHosts = Dictionary(grouping: commands?.hosts() ?? [], by: \.chip.id)
        var results: [PaletteContent] = []
        for host in hosts {
            let id = host.chip.id
            guard !id.isEmpty, byID[id]?.count == 1, let name = names[id], !name.isEmpty, work.isConnected(id) else { continue }
            let link = work.connection(id)
            // Scripted fixtures have no transport. For a paired Mac, absence
            // of both a cached identity and a current link is never a match.
            guard fixture || link != nil else { continue }
            let machine = PairSheetModel.shown(name)
            let spaces = Dictionary(grouping: host.work.workspaces, by: \.workspaceID)
            if let source = PaletteWorkspaceSource(id, in: owner) {
                let projects = Dictionary(grouping: host.work.projects, by: \.projectID)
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
            if let chat = owner.chat, chat.isReady(id), chat.connection(id) === link {
                let chats = Dictionary(grouping: host.work.chats, by: \.workspaceID)
                let byChat = Dictionary(grouping: host.work.chats, by: \.chatID)
                let connection = link.map(ObjectIdentifier.init)
                for space in host.work.workspaces where space.state == .ready {
                    let ws = space.workspaceID
                    guard !ws.isEmpty, spaces[ws]?.count == 1, !host.work.isChiefWorkspace(ws),
                          let records = chats[ws], records.count > 1 else { continue }
                    for record in records where !record.chatID.isEmpty && byChat[record.chatID]?.count == 1 {
                        let title = record.title.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !title.isEmpty else { continue }
                        results.append(PaletteContent(
                            target: .chat(workspace: ws, project: space.projectID, created: space.createdMs, chatCreated: record.createdMs),
                            id: DashboardRowKey(hostID: id, id: record.chatID), connection: connection, machine: machine,
                            title: PairSheetModel.shown(title), detail: PairSheetModel.shown(WorkspaceHeader.title(space))))
                    }
                }
            }
            guard let commands, let ideas, ideas.newIdea == nil, commands.isReady(id),
                  dashboardHosts[id]?.count == 1, dashboardHosts[id]?.first?.chip == host.chip else { continue }
            let connection = commands.connectionID(id)
            guard fixture || connection == link.map(ObjectIdentifier.init) else { continue }
            if let listed = ideas.lists.lists[id], ideas.loadedConnections[id] == connection {
                let grouped = Dictionary(grouping: listed, by: \.ideaID)
                for idea in listed where !idea.ideaID.isEmpty && grouped[idea.ideaID]?.count == 1 {
                    let key = DashboardRowKey(hostID: id, id: idea.ideaID)
                    results.append(PaletteContent(
                        target: .idea(created: idea.createdMs, edited: idea.editedMs), id: key, connection: connection, machine: machine,
                        title: DashboardIdeaRow(id: key, idea: idea).title, detail: PairSheetModel.shown(idea.summary)))
                }
            }
            guard let x = ideas.x, let page = x.hosts[id], page.filter == x.filter else { continue }
            let grouped = Dictionary(grouping: page.rows, by: \.id)
            for row in DashboardX.inXOrder(page.rows) where grouped[row.id]?.count == 1 && row.content.id == row.id.id {
                guard row.loadedConnection == connection, cut.map({ row.savedMs >= $0 }) ?? true else { continue }
                let first = DashboardXWords.shown(row.content.segments).prefix { !$0.isNewline }
                let line = first.trimmingCharacters(in: .whitespaces)
                let author = [row.content.authorName, row.content.username.isEmpty ? "" : "@\(row.content.username)"]
                    .filter { !$0.isEmpty }.joined(separator: " ")
                results.append(PaletteContent(
                    target: .post(saved: row.post.savedMs, sequence: row.post.seq), id: row.id, connection: connection, machine: machine,
                    title: line.isEmpty ? "Saved post" : PairSheetModel.shown(line), detail: PairSheetModel.shown(author)))
            }
        }
        return results
    }

    private func openContent(_ result: PaletteContent, in owner: DockWindowController) {
        let key = result.id
        guard !isOpen, !owner.root.hasSheet, owner.window?.attachedSheet == nil else { return }
        if case .workspace = result.target {
            // Returning focus while the palette closes can change the workspace list.
            guard owner.palette === self, self.owner === owner, loadedContent(in: owner).contains(result) else { return }
            owner.home.leave()
            owner.work?.show(workspaceID: key.id, onHost: key.hostID)
        } else if case .chat(let workspace, _, _, _) = result.target {
            let agent = DashboardAgent(id: key.id, hostID: key.hostID, workspaceID: workspace, name: "", model: "", task: "", status: .idle)
            DashboardController.openChat(agent, in: owner)
        } else if let dashboard = owner.dashboard {
            let ideas = DashboardIdeas.of(dashboard.model)
            owner.chief.leave()
            if case .idea(let created, _) = result.target {
                if let cut = ideas.x?.cutMs, created < cut { ideas.show(kind: .ideas) }
                ideas.show(key)
            } else {
                ideas.showPost(key)
            }
            if owner.home.isOn { owner.home.show(page: .ideas) } else { owner.openDashboard(page: .ideas) }
        }
    }
}
