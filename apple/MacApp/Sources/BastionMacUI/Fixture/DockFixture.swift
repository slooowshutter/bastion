import AppKit
import BastionKit

// Card A905. The sample window of Graphite Dock (v11): the workspace
// "Standings tie-break" of the fixture, each panel an empty tab with its
// title and a few lines of the fixture, until the real panels move in
// (docs/SWIFT-PORT.md step 4). Card A907: the chats are the real chat.
// Card A908: Changes, Files and Checks are the real review, and a file it
// opens is a tab with the chats. Card A910: Workspaces is the real list of
// workspaces, and the terminals are real terminals. Card A923: Search
// searches the sample's files (`ReviewSample.searchFiles`). Card A932: the
// status bar shows the items of "Calm" with the web's sample values.

extension Fixture {
    /// The two terminals of the sample of design 15:
    /// their id, title and host.
    static let dockTerminals = [("t-tests", "tests", "home"), ("t-zsh", "zsh", "this")]

    /// The dock window of the fixture, in the theme in front of `style`: the
    /// workspaces, the chats of the workspace "Standings tie-break", Changes,
    /// Files, Checks and Search, and the two terminals with their host's name
    /// from `fixture.json`, in the default layout of `DockLayout.standard`.
    /// The chats are the real chat of design 15's sample (card A907), with
    /// "Tie-break rule" and its approval card in front. Changes, Files and
    /// Checks are the real review of design 15's sample (card A908).
    /// Workspaces is the real list of design 15's eleven workspaces, with
    /// "Standings tie-break" selected, and each terminal is a real terminal
    /// with design 15's lines (card A910). Search searches the sample's
    /// files with no host (card A923). It reads and saves no layout until
    /// `keepLayout(in:)`.
    @MainActor
    /// Card A725. `newerHost`: Home Mac is newer than this app
    /// (`--newer-host`): its banner under the title bar, and the approval
    /// of the first chat with an option that this build does not know.
    public static func dockWindow(style: StyleModel, newerHost: Bool = false) throws -> DockWindowController {
        let chips = try shellModel().hosts
        let hosts = Dictionary(chips.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        let sample = chatWorkState()
        var states = chatStates()
        if newerHost, var first = states[chatIDs[0]] {
            for index in first.approvals.indices { first.approvals[index].request.options.append(.UNRECOGNIZED(9)) }
            states[chatIDs[0]] = first
        }
        let workspace = sample.workspaces.first { $0.workspaceID == chatWorkspaceID }

        let workShell = DockWorkShell()
        let records = sample.chats.filter { $0.workspaceID == chatWorkspaceID }.sorted { ($0.createdMs, $0.chatID) < ($1.createdMs, $1.chatID) }
        let chatHost = DockChatHost(chats: records.map { ($0.chatID, $0.title) }, style: style)
        let chats = chatHost.panels
        // Changes, Files and Checks; their counts come with the review's first render.
        let reviewHost = DockReviewHost(style: style)
        let search = SearchController()
        let terminals = dockTerminals.map { id, title, host in
            DockPanel(
                id: "term:\(id)", title: title, aside: hosts[host], monospaced: true,
                view: DockTerminalView(feed: Data((terminalLines[id] ?? "").utf8), style: style))
        }

        let tools = reviewHost.panels + [search.panel]
        let layout = DockLayout.standard(left: [workShell.panel.id], middle: chats.map(\.id), right: tools.map(\.id), bottom: terminals.map(\.id)).sizingSidebar()
        let window = DockWindowController(
            title: workspace?.name ?? chatWorkspaceID, branch: workspace?.branch ?? "", workspaceID: chatWorkspaceID,
            panels: [workShell.panel] + chats + tools + terminals, layout: layout, style: style)
        // Made after the window, whose theme is then in front: the views of
        // the work, the chat and the review take its colors from the start.
        let workHosts = chips.map { WorkHost(chip: $0, work: $0.id == workHostID ? sample : WorkState()) }
        // Card A3000. Chief's sample on Home Mac, off until `attachChiefSample` (`--chief`): the work, the chats
        // and through the work the Dashboard read their hosts through it.
        let chief = ChiefFixture(hostID: workHostID, work: sample)
        window.chiefSample = chief
        let work = WorkController(shell: workShell)
        work.hosts = { chief.hosts(workHosts) }
        work.notice = { text in NSLog("Bastion: %@", text) }
        window.work = work
        window.workShell = workShell
        workShell.join(window.dock, root: window.root, work: work)
        work.show(workspaceID: chatWorkspaceID, onHost: workHostID)
        // The chats, the review and the terminals stay those of this workspace.
        let selection = workspace.map { workspace in
            WorkSelection(hostID: workHostID, workspace: workspace, project: sample.projects.first { $0.projectID == workspace.projectID })
        }
        let made = DockFixtureMade()
        let chat = dockChat(
            on: chatHost,
            hosts: {
                chief.hosts(workHosts).map { host in
                    guard host.chip.id == workHostID else { return host }
                    var work = host.work
                    work.chats += made.chats
                    return WorkHost(chip: host.chip, work: work)
                }
            },
            selection: selection, states: { states[$0] ?? made.states[$0] })
        window.chat = chat
        window.dock.plusSource = plusSource(
            style: style, chips: chips, hostNames: hosts, made: made, dock: window.dock, chat: chat, chatHost: chatHost)
        chatHost.join(window.dock, chat: chat)
        // Card A3000. A command changed Chief's sample: the list of workspaces and the chats are drawn again.
        chief.onChange = { [weak work, weak chat] in
            work?.render()
            chat?.changed()
        }
        let review = dockReview(on: reviewHost, hosts: workHosts, selection: selection, chat: chat, work: work)
        review.showWorkspaces = { [weak dock = window.dock] in dock?.change { $0.add(DockWorkShell.panelID) } }
        reviewHost.home = { [weak chatHost] in chatHost?.home }
        window.review = review
        window.reviewHost = reviewHost
        reviewHost.join(window.dock, root: window.root, review: review)
        window.search = search
        search.join(window.dock)
        search.selection = { selection }
        search.hosts = { workHosts }
        search.sample = { [weak review] in review?.sample?.searchFiles }
        search.openLine = { [weak review] path, line in review?.openFile(path, line: line) }
        search.follow()
        window.attachData(sample: true)
        window.statusBar = StatusBarSample(items: statusBarItems { [weak reviewHost] kind in reviewHost?.show(kind) })
        if newerHost {
            window.root.setNewerHost(AppModel.newerText(hosts[workHostID] ?? workHostID)) { [weak root = window.root] in
                root?.setNewerHost(nil) {}
            }
        }
        // Card A1701: `--quiet-waits [state]`, from its own file (the program is not this card's).
        window.showQuietWaitsSample(arguments: CommandLine.arguments)
        // Card A1704: `--empty-project`.
        window.showA1704Samples(CommandLine.arguments)
        // Card A1703. `--add-project <state>`: "Add a project" over the window, for its pictures.
        window.showAddProjectSampleFromArguments()
        // Card A1704b: `--not-answering [state]`, from its own file.
        window.showA1704bSamples(CommandLine.arguments)
        // Card A1711: `--stage [state]`, from its own file.
        window.showA1711Samples(CommandLine.arguments)
        // Card A318: `--steer [state]`, from its own file.
        window.showSteerSample(arguments: CommandLine.arguments)
        return window
    }

    /// Card A932. The items of "Calm" with the web's sample values
    /// (testing-ui/app/variants/statusbar/items.tsx, on the workspace
    /// "Standings tie-break"), and no update. The branch and the checks
    /// bring the tab of Changes and of Checks forward with `show`, as the
    /// web's do; the menus of the other items come with the app's model.
    @MainActor
    static func statusBarItems(show: @escaping @MainActor (DrawerKind) -> Void) -> [StatusBarItem] {
        [
            StatusBarItem(
                .host, text: "Home Mac", tooltip: "Runs on Home Mac, over Tailscale, 18 ms", tone: .ok, menu: machinesMenu),
            StatusBarItem(
                .branch, text: "bern/standings-tie-break", tooltip: "On bern/standings-tie-break, 2 commits not pushed yet",
                click: { _ in show(.changes) }),
            StatusBarItem(
                .checks, text: "3 of 4", tooltip: "Checks: 3 of 4 passed, iOS simulator build running", tone: .busy,
                click: { _ in show(.checks) }),
            StatusBarItem(.servers, text: "2 running", tooltip: "2 servers and browsers run in this workspace", tone: .ok),
            StatusBarItem(.needsYou, text: "1 needs you", tooltip: "Waiting for you: Standings tie-break", tone: .warn),
            StatusBarItem(.cursor, text: "Ln 15, Col 22", tooltip: "Line 15, column 22 of score-fight.ts"),
            StatusBarItem(.model, text: "Opus 5.5", tooltip: "Opus 5.5 with extra high effort, for the chat in front"),
            StatusBarItem(.usage, text: "21%", tooltip: "Claude account b: 21% of the 5-hour window, 38% of the week. Resets at 4:10 AM"),
            StatusBarItem(.notifications, text: "3", tooltip: "3 notifications", tone: .accent),
        ]
    }

    /// Card A2501. "Restart to update" with the web's sample: Bastion 0.5.1
    /// is ready, and the chats of Home Mac go on. Its rows do nothing here.
    /// Not in `statusBarItems`: the a932_ tests hold that bar without it.
    @MainActor
    static var statusBarUpdate: StatusBarItem? {
        var state = AppStatusState()
        state.machines = [AppStatusState.Machine(id: "home", name: "Home Mac"), AppStatusState.Machine(id: "local", name: "This Mac", isLocal: true)]
        state.update = AppStatusState.Update(version: "0.5.1")
        return AppStatusWords.update(state, .none)
    }

    /// Card A3101. The menu of the machine item: Home Mac at work, this Mac,
    /// and a Work Mac that does not answer.
    @MainActor
    static var machinesMenu: StatusBarMenu? {
        var state = AppStatusState()
        state.machines = [
            AppStatusState.Machine(id: "home", name: "Home Mac", address: "home-mac", workspaces: 6, working: 2, needsYou: 1),
            AppStatusState.Machine(id: "local", name: "This Mac", isLocal: true, workspaces: 2),
            AppStatusState.Machine(id: "work", name: "Work Mac", state: .offline("no answer for 30 s")), a1702NeedsUpdate,
        ]
        state.hostID = "home"
        var actions = AppStatusActions.none
        actions.connectAgain = { _ in }
        actions.openMachines = {}
        return AppStatusWords.host(state, actions)?.menu
    }

    /// The controller of the sample chats, joined as design 15's window joined it,
    /// with no host to send its commands to, and the dock as its window.
    @MainActor
    private static func dockChat(
        on host: DockChatHost, hosts: @escaping @MainActor () -> [WorkHost], selection: WorkSelection?,
        states: @escaping @MainActor (String) -> ChatState?
    ) -> ChatController {
        let chat = ChatController(shell: host, defaults: nil)
        chat.selection = { selection }
        chat.hosts = hosts
        chat.sampleState = states
        chat.notice = { text in NSLog("Bastion: %@", text) }
        chat.changed = { [weak chat] in
            chat?.follow()
            chat?.render()
        }
        // The times of the reference picture, on every Mac.
        chat.now = { Date(timeIntervalSince1970: 1_794_493_380) }
        chat.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        chat.locale = Locale(identifier: "en_US_POSIX")
        chat.setAgentStatuses(AgentSamples.statuses, ofHost: workHostID)
        // The host's own lists, as `list_models { agent_id }` gives them: Claude Code's names its models.
        for agent in AgentSamples.agents where agent.kind != .acp && !agent.hasModelProvider {
            chat.setModelList(AgentSamples.models(ofAgent: agent.agentID), ofAgent: agent.agentID, onHost: workHostID)
        }
        return chat
    }

    /// Card A913. The "+" of the sample window: a new chat is a sample chat
    /// with its empty state, a new terminal a placeholder that shows a
    /// prompt, and each opens in the group of the "+" (the dock's
    /// `takeExpectedGroup`), in front.
    @MainActor
    private static func plusSource(
        style: StyleModel, chips: [HostChip], hostNames: [String: String], made: DockFixtureMade, dock: DockView, chat: ChatController,
        chatHost: DockChatHost
    ) -> DockPlusSource {
        DockPlusSource(
            agents: { [weak chat] in
                chat?.agents(onHost: workHostID).map { DockPlusSource.Agent(id: $0.agentID, name: $0.name) }
            },
            newChat: { [weak dock, weak chat, weak chatHost] _ in
                guard let dock, let chat, let chatHost else { return }
                let record = made.newChat()
                let all = chat.chats(ofWorkspace: chatWorkspaceID, onHost: workHostID)
                let update = chatHost.update(chats: all.map { (id: $0.chatID, title: $0.title) })
                let group = dock.takeExpectedGroup()
                for panel in update.added { dock.open(panel, in: group) }
                chat.send(ChatTabsAction.select(record.chatID))
            },
            machines: {
                chips.map { DockPlusSource.Machine(id: $0.id, name: $0.name, colorHex: $0.colorHex) }
            },
            newTerminal: { [weak dock] hostID in
                guard let dock else { return }
                let id = made.newTerminalID()
                let prompt = "\u{1B}[38;2;160;160;166m~/fitfight\u{1B}[0m \u{1B}[38;2;244;244;245m$\u{1B}[0m "
                let panel = DockPanel(
                    id: "term:\(id)", title: "zsh", aside: hostNames[hostID], monospaced: true,
                    view: DockTerminalView(feed: Data(prompt.utf8), style: style))
                dock.open(panel, in: dock.takeExpectedGroup())
            })
    }

    /// The review of design 15's sample (card A908), joined to the chat and
    /// to the work as design 15's window joined them, with the dock as its window: a
    /// file that the chat or the review opens is a tab with the chats.
    @MainActor
    private static func dockReview(
        on host: DockReviewHost, hosts: [WorkHost], selection: WorkSelection?, chat: ChatController, work: WorkController
    ) -> ReviewController {
        let review = ReviewController(shell: host)
        review.sample = reviewSample()
        review.selection = { selection }
        review.hosts = { hosts }
        review.changed = { [weak review] in
            review?.follow()
            review?.render()
        }
        review.notice = { [weak chat] text in
            NSLog("Bastion: %@", text)
            chat?.showNotice(text)
        }
        review.sendPrompt = { [weak chat] text, selection in
            _ = await chat?.sendPrompt(text, inWorkspace: selection.workspace.workspaceID, onHost: selection.hostID)
        }
        review.openDrawer = { [weak host] kind in host?.show(kind) }
        review.retryWorkspace = { [weak work] workspaceID in work?.send(WorkspaceBarAction.retry(workspaceID: workspaceID)) }
        review.openOrganizationSettings = { [weak work] organizationID in
            work?.send(WorkspaceListAction.organizationSettings(organizationID: organizationID))
        }
        review.otherSheetIsOpen = { [weak chat, weak work] in chat?.hasSheet == true || work?.sheet != nil }
        chat.otherSheetIsOpen = { [weak work] in work?.sheet != nil }
        chat.openFile = { [weak host] path in host?.open(path) }
        chat.showFolder = { [weak review] path in review?.showFolder(path) }
        chat.turnEdited = { [weak review] hostID, workspaceID in review?.turnEdited(hostID: hostID, workspaceID: workspaceID) }
        return review
    }
}

/// Card A913. The chats and terminals that the "+" of the sample window made.
@MainActor
final class DockFixtureMade {
    private(set) var chats: [BNChat] = []
    private(set) var states: [String: ChatState] = [:]
    private var terminals = 0

    /// A chat of the sample workspace with nothing said yet: its state has
    /// no entry, so the chat shows its empty state.
    func newChat() -> BNChat {
        var record = BNChat()
        record.chatID = "chat-new-\(chats.count + 1)"
        record.workspaceID = Fixture.chatWorkspaceID
        record.agent = "claude"
        record.account = "a"
        record.title = "New chat"
        record.model = "opus"
        record.effort = "xhigh"
        // After the sample chats, in the order of their making.
        record.createdMs = 1000 + UInt64(chats.count)
        record.activeMs = record.createdMs
        record.state = .idle
        var state = ChatState()
        state.chat = record
        chats.append(record)
        states[record.chatID] = state
        return record
    }

    func newTerminalID() -> String {
        terminals += 1
        return "t-new-\(terminals)"
    }
}
