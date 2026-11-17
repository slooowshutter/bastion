import AppKit
import PitwallKit

// Card A23 (lead). The chat of the selected workspace joined to its host:
// which chat shows, its tabs and its state dots, the list and the composer
// with their actions, the attachments, the approvals and "Restore to here".
// `AppModel` owns one controller and gives it the hosts. The fixture mode
// gives it sample chats. CONTRACTS-3.md sections 7, 8, 10, 11 and 15.

/// The chat that the window shows.
public struct ShownChat: Equatable, Sendable {
    public var hostID: String
    public var workspaceID: String
    public var chatID: String
}

@MainActor
public final class ChatController {
    /// The window of the chat (card A907): design 15's shell, or the dock.
    let shell: any ChatHost
    /// Where the selected chat, the seen position and the draft of each chat
    /// are kept. `nil`: only in memory (the fixture mode).
    let defaults: UserDefaults?

    // MARK: What the owner gives

    /// The selected workspace.
    var selection: @MainActor () -> WorkSelection? = { nil }
    /// The hosts in their order, with their chats.
    var hosts: @MainActor () -> [WorkHost] = { [] }
    /// The connection to a host. `nil`: there is none.
    public var connection: @MainActor (String) -> Connection? = { _ in nil }
    /// True when the connection to a host is ready: the owner can write.
    var isReady: @MainActor (String) -> Bool = { _ in true }
    /// Called after a change that the shell model shows (a dot, the tabs):
    /// the owner draws the shell again and calls `render`.
    var changed: @MainActor () -> Void = {}
    /// Every error of a chat command, for the log of the app.
    var notice: @MainActor (String) -> Void = { _ in }
    /// True while a sheet of another owner is over the window.
    var otherSheetIsOpen: @MainActor () -> Bool = { false }

    /// True while the owner looks at the window. A test sets its own.
    public var windowIsKey: @MainActor () -> Bool = { false }
    /// A chat that is not from a host: the fixture mode.
    public var sampleState: @MainActor (String) -> ChatState? = { _ in nil }
    /// For the times of the rows. The fixture mode pins them.
    public var timeZone = TimeZone.current
    public var locale = Locale.current
    /// Opens a link of the chat. Only `http`, `https` and `mailto` come here.
    public var openLink: @MainActor (URL) -> Void = { NSWorkspace.shared.open($0) }
    /// Asks the owner for files to attach, and calls back with them.
    public var chooseFiles: @MainActor (@escaping @MainActor ([URL]) -> Void) -> Void = { _ in }

    // MARK: Part 5 (card A42)

    /// What the controller keeps for part 5 (`ChatAgents.swift`).
    var part5 = AgentWiring()
    /// Where "Copy the install command" puts its text. A test gives its own.
    public var pasteboard: NSPasteboard = .general
    /// Opens a menu under a view: the agent menu, and the model picker of
    /// "Choose a model". A test sets its own: an open menu waits for a click.
    public var popUpMenu: @MainActor (NSMenu, NSView) -> Void = { menu, view in
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: view.isFlipped ? view.bounds.maxY : view.bounds.minY), in: view)
    }
    /// The confirmation of "Start a new session" (18.6). True: confirmed.
    /// A test sets its own.
    public var confirmNewSession: @MainActor (@escaping @MainActor (Bool) -> Void) -> Void = { _ in }
    /// Shows a terminal that the host opened for the owner: its tab is
    /// selected, in the Terminal drawer when a chat fills the middle.
    var showTerminal: @MainActor (_ hostID: String, _ terminalID: String) -> Void = { _, _ in }
    /// "Open a terminal there": `open_terminal` in the folder of the workspace.
    var openTerminalThere: @MainActor (_ hostID: String, _ workspaceID: String) -> Void = { _, _ in }
    /// "Open the file": the editor of part 6, at a path of the workspace.
    var openFile: @MainActor (String) -> Void = { _ in }
    /// "Show the folder": the Files drawer at a path of the workspace.
    var showFolder: @MainActor (String) -> Void = { _ in }

    // MARK: State

    public private(set) var shown: ShownChat?
    /// The chat on the screen, from its stream. `nil` with no connection.
    public private(set) var model: ChatModel?
    /// The selected chat of each workspace.
    private var selected: [String: String] = [:]
    /// A chat that this app just made, until its host lists it.
    private var made: [PWChat] = []
    private var expanded: [String: Set<String>] = [:]
    private var drafts: [String: String] = [:]
    private var unsavedDrafts: Set<String> = []
    private var draftSaver: Task<Void, Never>?
    private var seen: [String: UInt64] = [:]
    private var attachments: [String: [ComposerAttachment]] = [:]
    /// The block of each attachment that is on its host.
    private var uploaded: [String: PWAttachment] = [:]
    private var uploads: [String: Task<Void, Never>] = [:]
    /// Card A35: the change of account that the owner must confirm.
    public private(set) var accountChange: (chat: ShownChat, model: AccountChangeModel)?
    /// The chats in `LIMIT_WAIT` whose line the owner hid with "Wait",
    /// with the reset that the line named.
    private var limitsHidden: [String: UInt64] = [:]
    /// The chats whose choice of the limit line is on its way. By chat: a
    /// look at another chat and back does not let the owner send it twice.
    private var limitBusy: Set<String> = []
    /// The account that each waiting chat was on when it reached its
    /// limit: the line names it, also after the chat moved to another one
    /// (the engine keeps `LIMIT_WAIT` over a change of account).
    private var limitAccounts: [String: String] = [:]
    /// The turns of the chat on the screen that had a tool call of the
    /// kind `EDIT` (CONTRACTS-6.md 3.5).
    private var editTurns: Set<String> = []
    /// Called at the end of a turn that edited files, with the workspace.
    var turnEdited: @MainActor (_ hostID: String, _ workspaceID: String) -> Void = { _, _ in }
    /// For the limit line. The fixture mode pins it.
    public var now: @MainActor () -> Date = { Date() }
    /// The message that "Restore to here" asks about.
    private var restoring: (chat: ShownChat, n: UInt32)?
    /// The last error of a command of the chat on the screen.
    public private(set) var lastError: String?
    /// The rows of the list are older than the state.
    private var rowsAreStale = true
    /// The nested runs from the records that the rows of the list were made with.
    private var shownNested: [PWAgentEvent] = []
    /// `watchChat` and `unwatchChat` go to the connection in their order.
    private var watching: Task<Void, Never>?
    /// The chat on the screen is a new one: its composer gets the keyboard.
    private var wantsKeyboard = false

    let header = ChatHeaderView()
    let pane = ChatPaneView()
    var overlay: SheetOverlay?
    private var keyMonitor: Any?
    private var keyObserver: (any NSObjectProtocol)?

    public init(shell: any ChatHost, defaults: UserDefaults?) {
        self.shell = shell
        self.defaults = defaults
        windowIsKey = { [weak shell] in shell?.window?.isKeyWindow ?? false }
        chooseFiles = { [weak shell] done in
            let panel = NSOpenPanel()
            panel.allowsMultipleSelection = true
            panel.canChooseDirectories = false
            panel.prompt = "Attach"
            let finish: (NSApplication.ModalResponse) -> Void = { response in
                let urls = response == .OK ? panel.urls : []
                Task { @MainActor in done(urls) }
            }
            if let window = shell?.window {
                panel.beginSheetModal(for: window, completionHandler: finish)
            } else {
                panel.begin(completionHandler: finish)
            }
        }
        confirmNewSession = { [weak shell] done in
            let alert = NSAlert()
            alert.messageText = NoticeActions.newSessionConfirmation
            alert.addButton(withTitle: "Start a new session")
            alert.addButton(withTitle: "Cancel")
            guard let window = shell?.window else {
                done(alert.runModal() == .alertFirstButtonReturn)
                return
            }
            alert.beginSheetModal(for: window) { response in
                Task { @MainActor in done(response == .alertFirstButtonReturn) }
            }
        }
        header.tabs.onAction = { [weak self] action in self?.send(action) }
        header.onRename = { [weak self] chatID, title in self?.rename(chatID, to: title) }
        header.onRenameEnded = { [weak self] in self?.focusComposer() }
        pane.composer.onAction = { [weak self] action in self?.send(action) }
        pane.onDrop = { [weak self] files in self?.attach(files: files) }
        pane.onCloseNotice = { [weak self] in
            self?.lastError = nil
            self?.renderPane()
        }
        pane.list.onAction = { [weak self] action in self?.send(action) }
        pane.onLimitAction = { [weak self] action in self?.send(action) }
        pane.onOpenParent = { [weak self] chatID in self?.open(chatID) }
    }

    // MARK: - Which chat shows

    /// The chats of a workspace, in the order of `created_ms`.
    public func chats(ofWorkspace workspaceID: String, onHost hostID: String) -> [PWChat] {
        var chats = hosts().first { $0.chip.id == hostID }?.work.chats(ofWorkspace: workspaceID) ?? []
        let listed = Set(chats.map(\.chatID))
        made.removeAll { listed.contains($0.chatID) }
        chats.append(contentsOf: made.filter { $0.workspaceID == workspaceID })
        return chats.sorted { ($0.createdMs, $0.chatID) < ($1.createdMs, $1.chatID) }
    }

    /// The chat that the window shows for the selected workspace: the one
    /// that the owner selected there last, else the one that was active
    /// last. `nil` with no workspace, and for a workspace with no chat.
    private func target() -> ShownChat? {
        guard let selection = selection() else { return nil }
        let workspaceID = selection.workspace.workspaceID
        let chats = chats(ofWorkspace: workspaceID, onHost: selection.hostID)
        guard !chats.isEmpty else { return nil }
        if selected[workspaceID] == nil {
            selected[workspaceID] = defaults?.string(forKey: Self.selectedKey(workspaceID))
        }
        let chatID =
            chats.first { $0.chatID == selected[workspaceID] }?.chatID
            ?? chats.max { ($0.activeMs, $0.createdMs) < ($1.activeMs, $1.createdMs) }?.chatID
        return chatID.map { ShownChat(hostID: selection.hostID, workspaceID: workspaceID, chatID: $0) }
    }

    /// Follows the selection: lets go of the chat that showed and watches
    /// the one that shows now. Then the chat on the screen counts as seen.
    public func follow() {
        let next = target()
        if next != shown {
            saveDrafts()
            if let old = shown, let connection = connection(old.hostID) {
                inOrder { await connection.unwatchChat(old.chatID) }
            }
            shown = next
            model = nil
            lastError = nil
            editTurns = []
            header.endRename(commit: false)
            pane.replaceList()
            pane.list.onAction = { [weak self] action in self?.send(action) }
            rowsAreStale = true
            wantsKeyboard = next != nil
        }
        // The connection of a host can come after its workspace is selected.
        if let shown, model == nil, let connection = connection(shown.hostID) {
            model = ChatModel(chatID: shown.chatID, connection: connection)
            inOrder { await connection.watchChat(shown.chatID) }
        }
        markSeen()
    }

    private func inOrder(_ work: @escaping @Sendable () async -> Void) {
        let before = watching
        watching = Task {
            await before?.value
            await work()
        }
    }

    /// The state of a chat that this app holds: of the chat on the screen
    /// from its stream, or a sample of the fixture mode.
    private func state(of chatID: String) -> ChatState? {
        if let sample = sampleState(chatID) { return sample }
        // Before the first reset of its stream the state says nothing.
        if shown?.chatID == chatID, let state = model?.state, !state.chat.chatID.isEmpty { return state }
        return nil
    }

    /// The state of the chat on the screen. Empty until its stream starts.
    public var state: ChatState {
        guard let shown else { return ChatState() }
        return state(of: shown.chatID) ?? model?.state ?? ChatState()
    }

    // MARK: - Seen, and the dots

    private static func selectedKey(_ workspaceID: String) -> String { "pitwall.chat.selected.\(workspaceID)" }
    private static func seenKey(_ chatID: String) -> String { "pitwall.chat.seen.\(chatID)" }
    private static func draftKey(_ chatID: String) -> String { "pitwall.chat.draft.\(chatID)" }

    private func seenSeq(_ chatID: String) -> UInt64 {
        if let known = seen[chatID] { return known }
        let stored = UInt64(max(0, defaults?.integer(forKey: Self.seenKey(chatID)) ?? 0))
        seen[chatID] = stored
        return stored
    }

    /// The chat on the screen while the window is key: the owner saw its
    /// newest event.
    private func markSeen() {
        guard let shown, windowIsKey() else { return }
        let record = record(of: shown)
        let newest = max(record?.lastSeq ?? 0, state(of: shown.chatID)?.lastSeq ?? 0)
        guard newest > seenSeq(shown.chatID) else { return }
        seen[shown.chatID] = newest
        defaults?.set(Int(clamping: newest), forKey: Self.seenKey(shown.chatID))
    }

    func record(of chat: ShownChat) -> PWChat? {
        chats(ofWorkspace: chat.workspaceID, onHost: chat.hostID).first { $0.chatID == chat.chatID }
    }

    /// The dot of one chat. For a chat whose state this app holds, the
    /// state is newer than the record of the host list, and it knows if the
    /// last turn failed.
    public func dot(of chat: PWChat) -> AgentDot {
        var chat = chat
        var failed = false
        if let state = state(of: chat.chatID) {
            chat.state = state.sessionState
            chat.lastSeq = max(chat.lastSeq, state.lastSeq)
            chat.pendingApprovals = UInt32(clamping: state.approvals.count)
            let turns = state.entries.compactMap { entry -> ChatTurn? in
                if case .turn(let turn) = entry.body { return turn }
                return nil
            }
            failed = turns.last?.status == .failed
        }
        return AgentDot.of(chat: chat, seenSeq: seenSeq(chat.chatID), lastTurnFailed: failed)
    }

    /// The dot of a workspace: of all its chats.
    public func dot(ofWorkspace workspaceID: String, onHost hostID: String) -> AgentDot {
        AgentDot.of(workspace: chats(ofWorkspace: workspaceID, onHost: hostID).map { dot(of: $0) })
    }

    /// Every chat in the order of the rail, with its dot: the hosts in
    /// their order, the workspaces of each from the top of its list down,
    /// the chats of each in the order of their tabs. For the notifications,
    /// "Next Unread" and the count of the rail (CONTRACTS-6.md section 8).
    public func railDots() -> [ChatDotInfo] {
        var out: [ChatDotInfo] = []
        for host in hosts() {
            // An archived workspace is not in the rail: its chats do not count.
            let rows = WorkspaceList.sections(WorkController.active(host.work)).flatMap(\.projects).flatMap(\.rows)
            for row in rows {
                for chat in chats(ofWorkspace: row.id, onHost: host.chip.id) {
                    // The tool of the oldest approval: known for the chat on the screen.
                    let tool = shown?.chatID == chat.chatID ? (state(of: chat.chatID)?.approvals.first?.request.toolName ?? "") : ""
                    out.append(
                        ChatDotInfo(
                            id: chat.chatID, workspaceID: row.id, workspaceName: row.name, chatTitle: chat.title, dot: dot(of: chat),
                            approvalTool: tool))
                }
            }
        }
        return out
    }

    /// The host of a workspace, for a chat that a notification names.
    public func hostID(ofWorkspace workspaceID: String) -> String? {
        hosts().first { $0.work.workspaces.contains { $0.workspaceID == workspaceID } }?.chip.id
    }

    static func color(of dot: AgentDot) -> NSColor {
        switch dot {
        case .needsYou: Theme.Color.orange
        case .working: Theme.Color.amber
        case .error: Theme.Color.del
        case .unread: Theme.Color.blue
        case .idle: Theme.Color.faint
        }
    }

    private static func hex(_ color: NSColor) -> String {
        guard let srgb = color.usingColorSpace(.sRGB) else { return "#000000" }
        return String(
            format: "#%02x%02x%02x", Int((srgb.redComponent * 255).rounded()), Int((srgb.greenComponent * 255).rounded()),
            Int((srgb.blueComponent * 255).rounded()))
    }

    // MARK: - The shell

    /// The model of the shell with what the chats add. In the rail: a
    /// workspace that is ready and has a chat shows the dot of its agents,
    /// and its label says the state. In the header of a workspace that
    /// shows a chat: the branch with its mark, as design 15 has it, in place
    /// of the long line of part 2. In the Terminal drawer: the name of the
    /// workspace.
    public func decorate(_ model: ShellModel, railHostID: String?) -> ShellModel {
        var model = model
        if let hostID = railHostID, let work = hosts().first(where: { $0.chip.id == hostID })?.work {
            for group in model.rail.indices {
                for index in model.rail[group].items.indices {
                    let item = model.rail[group].items[index]
                    guard let workspace = work.workspaces.first(where: { $0.workspaceID == item.id }), workspace.state == .ready,
                        !chats(ofWorkspace: item.id, onHost: hostID).isEmpty
                    else { continue }
                    let dot = dot(ofWorkspace: item.id, onHost: hostID)
                    model.rail[group].items[index].colorHex = Self.hex(Self.color(of: dot))
                    model.rail[group].items[index].pulses = dot == .working
                    model.rail[group].items[index].label = "\(item.label), \(dot.label.lowercased())"
                }
            }
        }
        if shown != nil, let selection = selection() {
            if !selection.workspace.branch.isEmpty {
                model.subtitle = selection.workspace.branch
                model.subtitleSymbol = ShellModel.branchSymbol
            }
            if model.drawer == .terminal {
                model.drawerMeta = WorkspaceHeader.title(selection.workspace)
            }
        }
        return model
    }

    /// Puts the tabs, the pane and the question into the shell, as the
    /// state says now.
    public func render() {
        installHooks()
        guard let selection = selection() else {
            shell.setHeaderCenter(nil, width: 0)
            shell.setChat(nil)
            renderSheet()
            return
        }
        let chats = chats(ofWorkspace: selection.workspace.workspaceID, onHost: selection.hostID)
        // A workspace that is not ready has no agent yet: no "+".
        if chats.isEmpty && selection.workspace.state != .ready {
            shell.setHeaderCenter(nil, width: 0)
        } else {
            // A nested chat sits right after its parent (CONTRACTS-4.md 11.6).
            let tabs = NestedRuns.ordered(chats).map { ChatTab(id: $0.chat.chatID, title: $0.chat.title, dot: dot(of: $0.chat), depth: $0.depth, orphan: $0.orphan) }
            if header.tabs.tabs != tabs { header.tabs.tabs = tabs }
            if header.tabs.selectedID != shown?.chatID { header.tabs.selectedID = shown?.chatID }
            // Card A42: the arrow of the agent menu, for a host with a registry.
            let showsAgentMenu = !agents(onHost: selection.hostID).isEmpty
            if header.tabs.showsAgentMenu != showsAgentMenu { header.tabs.showsAgentMenu = showsAgentMenu }
            shell.setHeaderCenter(header, width: header.fittingSize.width)
            header.needsLayout = true
        }
        if shown == nil {
            shell.setChat(nil)
        } else {
            renderPane()
            shell.setChat(pane)
            // A chat that just came on the screen takes the keyboard.
            if wantsKeyboard {
                wantsKeyboard = false
                focusComposer()
            }
        }
        renderSheet()
    }

    /// True while the middle of the window is a chat.
    public var showsChat: Bool { shown != nil }

    /// The list and the composer of the chat on the screen.
    func renderPane() {
        guard let shown else { return }
        let state = state
        let record = record(of: shown) ?? state.chat
        let host = hosts().first { $0.chip.id == shown.hostID }?.chip

        let list = pane.list
        if list.host != host { list.host = host }
        let name = selection().map { WorkspaceHeader.title($0.workspace) } ?? ""
        let empty = name.isEmpty ? "Ask for a change." : "New chat in \(name). Ask for a change."
        if list.emptyText != empty { list.emptyText = empty }
        let open = expanded[shown.chatID] ?? []
        if list.expanded != open { list.expanded = open }
        // Card A42: the buttons under a notice, and the ones that the owner hid.
        let context = noticeContext(of: shown, record: record, state: state)
        if list.noticeContext != context { list.noticeContext = context }
        let kept = keptNotices(of: shown.chatID)
        if list.keptNotices != kept { list.keptNotices = kept }
        let nested = nestedRuns(of: shown, state: state)
        if rowsAreStale || nested != shownNested {
            rowsAreStale = false
            shownNested = nested
            list.setRows(ChatRows.make(state, nestedRuns: nested, timeZone: timeZone, locale: locale), hasOlder: state.hasOlder && model != nil)
        }
        pane.parent = parentLink(of: record, in: shown)
        // The list draws at the next display frame. With no window on the
        // screen (a screenshot, a test) there is no frame.
        pane.applyOffScreen()

        var composer = ComposerModel()
        composer.draft = draft(of: shown.chatID)
        composer.modelID = record.model
        composer.effort = record.effort
        // The account picker (card A36a): only an agent `claude` changes
        // its account, and only among the accounts of its organization.
        let names = accountNames(of: shown, agent: record.agent)
        composer.account = record.account
        // A chat on the default account "a" can move to a named one too.
        composer.accounts = names.isEmpty || names.contains(record.account) ? names : [record.account] + names
        // Card A42: the agent chip, and the pickers by capability (18.1,
        // 18.2). A host with no registry is of an older part: no chip.
        if !agents(onHost: shown.hostID).isEmpty {
            composer.agentName = AgentChoices.name(of: record.agent, in: agents(onHost: shown.hostID))
        }
        if !record.capabilities.isEmpty {
            composer.capabilities = record.capabilities
            if ChatCapabilities(record.capabilities).hasModelList {
                composer.modelList = modelList(of: shown, model: record.model)
            }
        }
        composer.attachments = attachments[shown.chatID] ?? []
        composer.queue = ChatRows.queue(state)
        composer.hostName = host?.name ?? ""
        composer.hostColorHex = host?.colorHex ?? ""
        switch state.sessionState {
        case .starting, .running, .compacting: composer.isRunning = true
        default: composer.isRunning = false
        }
        composer.isEnabled = isReady(shown.hostID)
        if pane.composer.model != composer {
            pane.composer.model = composer
            pane.routeDropsToThePane()
            pane.needsLayout = true
        }
        pane.notice = lastError
        pane.limit = limitModel(of: shown, record: record, state: state, names: names)
    }

    /// The nested runs of a chat that its state does not hold: for each
    /// chat of the workspace whose parent it is and that no `nested_run`
    /// event of `state` named (an event older than the rows read so far), a
    /// run made from the record of that chat at its `created_ms`.
    private func nestedRuns(of chat: ShownChat, state: ChatState) -> [PWAgentEvent] {
        var events: [PWAgentEvent] = []
        var named = Set(state.nestedRuns.compactMap { event -> String? in
            if case .nestedRun(let run)? = event.body { return run.chatID }
            return nil
        })
        for child in chats(ofWorkspace: chat.workspaceID, onHost: chat.hostID)
        where child.parentChatID == chat.chatID && named.insert(child.chatID).inserted {
            var run = PWNestedRun()
            run.chatID = child.chatID
            run.agent = child.agent
            run.model = child.model
            run.title = child.title
            var event = PWAgentEvent()
            event.tsMs = child.createdMs
            event.body = .nestedRun(run)
            events.append(event)
        }
        return events
    }

    /// The head of a nested chat: its parent, with the title when the
    /// parent is a chat of the workspace. `nil` for a chat of the owner.
    private func parentLink(of record: PWChat, in chat: ShownChat) -> ParentLink? {
        let parentID = record.parentChatID
        guard !parentID.isEmpty, parentID != record.chatID else { return nil }
        let parent = chats(ofWorkspace: chat.workspaceID, onHost: chat.hostID).first { $0.chatID == parentID }
        return ParentLink(title: parent?.title, chatID: parentID)
    }

    /// The names of the accounts that a chat can run under. Empty for an
    /// agent that has one account only.
    private func accountNames(of chat: ShownChat, agent: String) -> [String] {
        // Card A42: a Codex chat changes its account too, among the Codex
        // accounts of its organization, unless its entry names a model
        // provider (CONTRACTS-5.md 3.6, 18.2).
        let entry = agentEntry(agent, onHost: chat.hostID)
        let kind: String
        switch entry.kind {
        case .claude: kind = "claude"
        case .codex where entry.modelProvider.provider.isEmpty: kind = "codex"
        default: return []
        }
        guard let selection = selection(), selection.workspace.workspaceID == chat.workspaceID,
            let work = hosts().first(where: { $0.chip.id == chat.hostID })?.work,
            let organization = work.organizations.first(where: { $0.organizationID == selection.project?.organizationID })
        else { return [] }
        if kind == "claude" { return ChatAccounts.names(of: organization.accounts) }
        var names: [String] = []
        for account in organization.accounts where account.agent == kind && !names.contains(account.name) {
            names.append(account.name)
        }
        return names.isEmpty ? ["a"] : names
    }

    /// The line of a chat that waits at a limit, or `nil`: the chat does
    /// not wait, or the owner chose "Wait" for this reset.
    private func limitModel(of chat: ShownChat, record: PWChat, state: ChatState, names: [String]) -> LimitWaitModel? {
        // The stream is newer than the list of the host, when it has started.
        let waits = state.chat.chatID.isEmpty ? record.state == .limitWait : state.sessionState == .limitWait
        guard waits else {
            limitsHidden[chat.chatID] = nil
            limitAccounts[chat.chatID] = nil
            return nil
        }
        // The account at its limit is the one the chat was on when it
        // began to wait, not the one the owner moved it to since.
        let limited = limitAccounts[chat.chatID] ?? record.account
        limitAccounts[chat.chatID] = limited
        let resets = max(record.resetsAtMs, state.chat.resetsAtMs)
        if limitsHidden[chat.chatID] == resets { return nil }
        var model = LimitWaitModel()
        model.text = ChatAccounts.limitText(account: limited, resetsAtMs: resets, now: now(), timeZone: timeZone, locale: locale)
        // Every account but the limited one: also the one the chat is on
        // now, when it was moved and its turn did not start ("try again").
        let all = names.contains(record.account) ? names : [record.account] + names
        model.otherAccounts = ChatAccounts.others(all, current: limited)
        model.isEnabled = isReady(chat.hostID) && !limitBusy.contains(chat.chatID)
        return model
    }

    func renderSheet() {
        if let accountChange {
            if let sheet = overlay?.content as? AccountChangeSheet {
                if sheet.model != accountChange.model { sheet.model = accountChange.model }
                return
            }
            let sheet = AccountChangeSheet(model: accountChange.model)
            sheet.onAction = { [weak self] action in self?.send(action) }
            let view = SheetOverlay(content: sheet, size: AccountChangeSheet.size)
            view.onCancel = { [weak self] in self?.send(AccountChangeAction.cancel) }
            overlay = view
            shell.setSheet(view)
            shell.window?.makeFirstResponder(view)
            return
        }
        // Card A42: the agents sheet, its form, "Start anyway" and a
        // restore that needs the owner.
        if renderAgentSheet() { return }
        guard restoring != nil else {
            if overlay != nil {
                overlay = nil
                shell.setSheet(nil)
                focusComposer()
            }
            return
        }
        guard !(overlay?.content is RestoreSheet) else { return }
        let sheet = RestoreSheet()
        sheet.onCancel = { [weak self] in self?.cancelRestore() }
        sheet.onConfirm = { [weak self] in self?.confirmRestore() }
        let view = SheetOverlay(content: sheet, size: RestoreSheet.size)
        view.onCancel = { [weak self] in self?.cancelRestore() }
        overlay = view
        shell.setSheet(view)
        shell.window?.makeFirstResponder(view)
    }

    /// True while the question of this controller is over the window.
    public var hasSheet: Bool { restoring != nil || accountChange != nil || part5.sheet != nil }

    /// Gives the keyboard to the text of the composer.
    public func focusComposer() {
        guard shown != nil, !hasSheet, !otherSheetIsOpen(), let text = pane.composerText, text.window != nil else { return }
        text.window?.makeFirstResponder(text)
    }

    /// True when the keyboard is in the chat: in its list or its composer.
    public var hasKeyboard: Bool {
        guard let responder = pane.window?.firstResponder as? NSView else { return false }
        return responder.isDescendant(of: pane)
    }

    private func installHooks() {
        if keyObserver == nil {
            // The owner looks at the window again: its chat is seen.
            keyObserver = NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) {
                [weak self] note in
                let window = note.object as? NSWindow
                MainActor.assumeIsolated {
                    guard let self, window === self.shell.window else { return }
                    self.changed()
                }
            }
        }
        if keyMonitor == nil {
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, event.window === self.shell.window, self.handleKey(event) else { return event }
                return nil
            }
        }
    }

    // MARK: - What the connection tells

    /// An event of `chatEvents` of a host.
    public func receive(_ event: ChatEvent, from hostID: String) {
        guard let shown, shown.hostID == hostID, let model else { return }
        switch event {
        case .streamFailed(let chatID, _, let message):
            if chatID == shown.chatID { fail("The stream of this chat stopped", message) }
            return
        case .catchingUp:
            // The Mac shows no "catching up" mark for a chat.
            return
        case .reset, .event:
            break
        }
        let before = shellKey()
        model.receive(event)
        noteEdits(event, of: shown)
        stateChanged(from: before)
    }

    /// CONTRACTS-6.md 3.5: the files and the diff are read again at the
    /// end of a turn that had a tool call of the kind `EDIT`, not at each call.
    private func noteEdits(_ event: ChatEvent, of chat: ShownChat) {
        guard case .event(let chatID, let event) = event, chatID == chat.chatID else { return }
        switch event.body {
        case .itemStarted(let started)? where started.item.toolKind == .edit: editTurns.insert(event.turnID)
        case .itemUpdated(let updated)? where updated.item.toolKind == .edit: editTurns.insert(event.turnID)
        case .itemCompleted(let completed)? where completed.item.toolKind == .edit: editTurns.insert(event.turnID)
        case .turnCompleted?:
            if editTurns.remove(event.turnID) != nil { turnEdited(chat.hostID, chat.workspaceID) }
        default: break
        }
    }

    /// A message of the `host` stream of a host: the record of the chat on
    /// the screen may be in it.
    public func receive(_ message: PWHostMessage, from hostID: String) {
        guard shown?.hostID == hostID, let model else { return }
        let before = model.state
        model.receive(message)
        if model.state != before { rowsAreStale = true }
    }

    /// What the shell model shows of the chat on the screen.
    private func shellKey() -> [AgentDot] {
        guard let shown else { return [] }
        return [record(of: shown).map { dot(of: $0) } ?? .idle]
    }

    /// The state of the chat on the screen changed. The pane is drawn
    /// again. The whole shell only when a dot changed: a text that streams
    /// changes many times each second.
    private func stateChanged(from before: [AgentDot]) {
        rowsAreStale = true
        markSeen()
        if shellKey() != before {
            changed()
        } else {
            renderPane()
        }
    }

    // MARK: - The tabs

    func send(_ action: ChatTabsAction) {
        guard let selection = selection() else { return }
        let workspaceID = selection.workspace.workspaceID
        switch action {
        case .select(let chatID):
            select(chatID, inWorkspace: workspaceID)
            changed()
            focusComposer()
        case .new:
            Task { await self.newChat(inWorkspace: workspaceID, onHost: selection.hostID) }
        case .rename(let chatID):
            let title = chats(ofWorkspace: workspaceID, onHost: selection.hostID).first { $0.chatID == chatID }?.title ?? ""
            header.beginRename(chatID, title: title)
        case .agentMenu:
            openAgentMenu()
        }
    }

    private func select(_ chatID: String, inWorkspace workspaceID: String) {
        selected[workspaceID] = chatID
        defaults?.set(chatID, forKey: Self.selectedKey(workspaceID))
    }

    /// "+": a new chat with the defaults of the host, selected. Returns its
    /// ID, or `nil` when the host refused: the notice says why. `agent`
    /// (card A42): the agent chosen in the menu of "+"; `nil`, the agent
    /// that the workspace used last (CONTRACTS-5.md 18.1).
    @discardableResult
    public func newChat(inWorkspace workspaceID: String, onHost hostID: String, agent: String? = nil) async -> String? {
        guard let connection = connection(hostID) else {
            fail("No chat was made", "no connection to this host")
            return nil
        }
        let agentID = agentForNewChat(inWorkspace: workspaceID, onHost: hostID, chosen: agent)
        do {
            let chat = try await connection.createChat(workspaceID: workspaceID, agent: agentID)
            // The agent of the menu is the one that "+" takes from now on.
            if agent != nil, !agentID.isEmpty { rememberAgent(agentID, inWorkspace: workspaceID) }
            made.append(chat)
            select(chat.chatID, inWorkspace: workspaceID)
            changed()
            focusComposer()
            return chat.chatID
        } catch {
            fail("No chat was made", error)
            return nil
        }
    }

    /// The new title of a chat, from the field of design 15's header or of
    /// a tab of the dock (card A919).
    func rename(_ chatID: String, to title: String) {
        guard let hostID = selection()?.hostID else { return }
        command("The chat was not renamed", onHost: hostID) { _ = try await $0.updateChat(chatID, title: title) }
    }

    // MARK: - The list

    func send(_ action: ChatListAction) {
        guard let shown else { return }
        switch action {
        case .loadOlder:
            guard let model else { return }
            Task {
                do {
                    try await model.loadOlder()
                    guard self.model === model else { return }
                    self.rowsAreStale = true
                    self.renderPane()
                } catch {
                    self.fail("The older messages were not read", error)
                }
            }
        case .openLink(let url):
            // The list sends only these three. A link never opens anything else.
            guard let scheme = url.scheme?.lowercased(), ["http", "https", "mailto"].contains(scheme) else { return }
            openLink(url)
        case .toggle(let key):
            var open = expanded[shown.chatID] ?? []
            if open.contains(key) { open.remove(key) } else { open.insert(key) }
            expanded[shown.chatID] = open
            renderPane()
        case .restore(let n):
            restoring = (shown, n)
            renderSheet()
        case .answer(let requestID, let allow):
            answer(requestID, allow: allow)
        case .choose(let requestID, let answer):
            self.answer(requestID, with: answer)
        case .notice(let rowID, let action):
            run(action, rowID: rowID)
        case .decide(let requestID, let option):
            answer(requestID, decision: option)
        case .openChat(let chatID):
            open(chatID)
        }
    }

    /// "Allow" or "Deny" of an approval of the chat on the screen.
    public func answer(_ requestID: String, allow: Bool) {
        answer(requestID, decision: allow ? .allowOnce : .deny)
    }

    /// An option of an approval of the chat on the screen: "Allow once",
    /// "Always" or "Deny" of an engine question (CONTRACTS-4.md 9 rule 3).
    public func answer(_ requestID: String, decision: PWApprovalOption) {
        guard let shown else { return }
        command("The answer was not sent", onHost: shown.hostID) {
            try await $0.answerApproval(requestID, in: shown.chatID, decision: decision)
        }
    }

    /// Shows another chat of the workspace on the screen: the nested chat
    /// of a `nested_run` row, or the parent of a nested chat.
    func open(_ chatID: String) {
        guard let shown else { return }
        select(chatID, inWorkspace: shown.workspaceID)
        changed()
        focusComposer()
    }

    /// A key of the window. While the first approval waits and the composer
    /// has no text, Return allows it and Escape denies it. True: the key
    /// was used. Only while the keyboard is in the chat or nowhere: a key
    /// that the owner types into a terminal or a sheet answers nothing.
    public func handleKey(_ event: NSEvent) -> Bool {
        let isReturn = event.keyCode == 36 || event.keyCode == 76
        guard isReturn || event.keyCode == 53 else { return false }
        guard event.modifierFlags.intersection([.shift, .option, .control, .command]).isEmpty else { return false }
        guard shown != nil, !hasSheet, !otherSheetIsOpen(), header.renamingID == nil else { return false }
        guard let approval = state.approvals.first else { return false }
        let text = pane.composerText
        guard text?.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true, text?.hasMarkedText() != true else { return false }
        guard (attachments[shown?.chatID ?? ""] ?? []).isEmpty else { return false }
        let responder = pane.window?.firstResponder
        guard responder == nil || responder === pane.window || hasKeyboard else { return false }
        // Card A42: a card of part 5 answers with its own buttons. Return
        // takes the first that allows, Escape the first that denies; a card
        // with no usable choice has no answer for Return.
        if !ApprovalChoices.isPartThree(approval.request) {
            let style: ApprovalButtonStyle = isReturn ? .allow : .deny
            guard let button = ApprovalChoices.make(approval.request).first(where: { $0.style == style }) else { return false }
            answer(approval.id, with: button.answer)
            return true
        }
        answer(approval.id, allow: isReturn)
        return true
    }

    // MARK: - Restore

    /// "Restore" of the question.
    public func confirmRestore() {
        guard let (chat, n) = restoring else { return }
        restoring = nil
        renderSheet()
        // Card A42: the call of part 5, whose result can be `check_needed`.
        restore(chat, n: n, check: .unspecified)
    }

    /// "Cancel" of the question: nothing changes.
    public func cancelRestore() {
        guard restoring != nil else { return }
        restoring = nil
        renderSheet()
    }

    // MARK: - The composer

    private func draft(of chatID: String) -> String {
        if let known = drafts[chatID] { return known }
        let stored = defaults?.string(forKey: Self.draftKey(chatID)) ?? ""
        drafts[chatID] = stored
        return stored
    }

    /// Writes the drafts that changed. While the owner types, at most one
    /// time each second. The app calls it when it stops: the last words
    /// typed must not wait for a timer that never fires (review finding 19).
    func saveDrafts() {
        draftSaver?.cancel()
        draftSaver = nil
        for chatID in unsavedDrafts {
            let text = drafts[chatID] ?? ""
            if text.isEmpty {
                defaults?.removeObject(forKey: Self.draftKey(chatID))
            } else {
                defaults?.set(text, forKey: Self.draftKey(chatID))
            }
        }
        unsavedDrafts = []
    }

    private func setDraft(_ text: String, of chatID: String) {
        drafts[chatID] = text
        unsavedDrafts.insert(chatID)
        guard draftSaver == nil else { return }
        draftSaver = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            self?.saveDrafts()
        }
    }

    func send(_ action: ComposerAction) {
        guard let shown else { return }
        let chatID = shown.chatID
        switch action {
        case .draftChanged(let text):
            setDraft(text, of: chatID)
            // The box grows with its text.
            var composer = pane.composer.model
            composer.draft = text
            pane.composer.model = composer
            pane.needsLayout = true
        case .send(let text):
            sendPrompt(text, to: shown)
        case .stop:
            command("The turn was not stopped", onHost: shown.hostID) { try await $0.interruptChat(chatID, cancelQueued: false) }
        case .pickModel(let id):
            pick(model: id, in: shown)
        case .pickEffort(let id):
            pick(effort: id, in: shown)
        case .modelMenuOpened, .retryModels:
            // Card A42: the list of the engine, asked at each open (11.3).
            askModels(shown, model: record(of: shown)?.model ?? state.chat.model)
            renderPane()
        case .pickAccount(let name):
            // The owner confirms first: the sheet lists the costs (card A36a).
            var change = AccountChangeModel()
            change.from = record(of: shown)?.account ?? state.chat.account
            change.to = name
            guard change.from != name else { return }
            accountChange = (shown, change)
            renderSheet()
        case .attach:
            chooseFiles { [weak self] files in
                guard let self, self.shown == shown else { return }
                self.attach(files: files)
            }
        case .paste(let items):
            for item in items {
                switch item {
                case .file(let url): attach(file: url, to: shown)
                case .image(let data, let mediaType): attach(data, name: pastedName(in: chatID), mediaType: mediaType, to: shown)
                }
            }
        case .removeAttachment(let id):
            uploads.removeValue(forKey: id)?.cancel()
            uploaded[id] = nil
            attachments[chatID]?.removeAll { $0.id == id }
            renderPane()
        case .cancelQueued(let promptID):
            command("The prompt was not taken back", onHost: shown.hostID) { try await $0.cancelPrompt(promptID, in: chatID) }
        case .dictate:
            focusComposer()
            NSApp.sendAction(Selector(("startDictation:")), to: nil, from: nil)
        }
    }

    // MARK: - The account (cards A36a and A36b)

    /// The confirmation of a change of account.
    func send(_ action: AccountChangeAction) {
        guard let (chat, model) = accountChange else { return }
        switch action {
        case .cancel:
            guard !model.isChanging else { return }
            accountChange = nil
            renderSheet()
        case .confirm(let account):
            guard !model.isChanging else { return }
            guard let connection = connection(chat.hostID) else {
                accountChange?.model.error = "no connection to this host"
                renderSheet()
                return
            }
            accountChange?.model.isChanging = true
            accountChange?.model.error = ""
            renderSheet()
            // A chat that waits at a limit goes on at once on the account
            // that the owner chose (CONTRACTS-6.md 9.2): the engine changes
            // the account and keeps `LIMIT_WAIT` until a turn starts.
            let waits = limitAccounts[chat.chatID] != nil
            Task {
                do {
                    _ = try await connection.updateChat(chat.chatID, account: account)
                    if waits {
                        do {
                            try await connection.retryChat(chat.chatID)
                        } catch {
                            // The account changed; the line keeps a button for the turn.
                            self.fail("The chat is on \(ChatAccounts.label(account).lowercased()) now, but its turn did not start", error)
                        }
                    }
                    guard self.accountChange?.chat == chat else { return }
                    self.accountChange = nil
                    self.renderSheet()
                    self.changed()
                } catch {
                    guard self.accountChange?.chat == chat else { return }
                    // The sheet stays, with the reason: the owner tries again or cancels.
                    self.accountChange?.model.isChanging = false
                    self.accountChange?.model.error = Self.text(of: error)
                    self.renderSheet()
                }
            }
        }
    }

    /// The line of a chat that waits at a limit.
    func send(_ action: LimitWaitAction) {
        guard let shown else { return }
        switch action {
        case .wait:
            // Nothing starts by itself (CONTRACTS-6.md 9.2): the line goes
            // until the chat waits at another reset.
            limitsHidden[shown.chatID] = max(record(of: shown)?.resetsAtMs ?? 0, state.chat.resetsAtMs)
            renderPane()
        case .continueOn(let account):
            guard !limitBusy.contains(shown.chatID) else { return }
            guard let connection = connection(shown.hostID) else {
                fail("The chat did not change its account", "no connection to this host")
                return
            }
            limitBusy.insert(shown.chatID)
            renderPane()
            // The chat is on that account already (a change whose turn did
            // not start): only the turn is asked again.
            let current = record(of: shown)?.account ?? state.chat.account
            Task {
                do {
                    // The change first, then the turn again (9.2).
                    if account != current { _ = try await connection.updateChat(shown.chatID, account: account) }
                    try await connection.retryChat(shown.chatID)
                } catch {
                    self.fail("The chat did not go on with \(ChatAccounts.label(account).lowercased())", error)
                }
                self.limitBusy.remove(shown.chatID)
                if self.shown == shown { self.renderPane() }
            }
        }
    }

    /// Sends a prompt of the app itself to a chat of a workspace: the one
    /// on the screen, or a new one when the workspace has none (the button
    /// "Rebase", CONTRACTS-6.md section 6). False: the host refused, and
    /// the line above the composer says why.
    @discardableResult
    public func sendPrompt(_ text: String, inWorkspace workspaceID: String, onHost hostID: String) async -> Bool {
        var chatID = shown.flatMap { $0.workspaceID == workspaceID && $0.hostID == hostID ? $0.chatID : nil }
        if chatID == nil {
            chatID = await newChat(inWorkspace: workspaceID, onHost: hostID)
        }
        guard let chatID else { return false }
        guard let connection = connection(hostID) else {
            fail("The prompt was not sent", "no connection to this host")
            return false
        }
        var block = PWPromptBlock()
        block.text = text
        do {
            // Through the model of the chat on the screen, so the prompt
            // shows as "Sending" at once.
            if let model, model.chatID == chatID {
                try await model.send([block])
                if self.model === model { stateChanged(from: shellKey()) }
            } else {
                _ = try await connection.sendPrompt([block], to: chatID)
            }
            return true
        } catch {
            fail("The prompt was not sent", error)
            return false
        }
    }

    /// Shows a chat of a workspace: a click on a notification, and "Next
    /// Unread". The owner selects the workspace.
    public func show(_ chatID: String, inWorkspace workspaceID: String) {
        select(chatID, inWorkspace: workspaceID)
    }

    /// The prompt of the composer: its text, then one block for each
    /// attachment that is ready. The draft and the chips are cleared. When
    /// the host refuses, they come back: the text into the box, above what
    /// the owner wrote since, with a blank line between them. A text above
    /// `PROMPT_TEXT_MAX_BYTES` (CONTRACTS-3.md 7.2) is not sent, and the
    /// draft stays as it is.
    private func sendPrompt(_ text: String, to chat: ShownChat) {
        // Before the draft is cleared: the composer keeps a text this large
        // in its box (review finding 6).
        guard text.utf8.count <= Limits.promptTextMaxBytes else {
            fail("The prompt was not sent", "its text is larger than \(Limits.promptTextMaxBytes / 1024) KB")
            return
        }
        let files = attachments[chat.chatID] ?? []
        var blocks: [PWPromptBlock] = []
        if !text.isEmpty {
            var block = PWPromptBlock()
            block.text = text
            blocks.append(block)
        }
        for file in files {
            guard case .ready = file.state, let attachment = uploaded[file.id] else { continue }
            var block = PWPromptBlock()
            block.attachment = attachment
            blocks.append(block)
        }
        guard !blocks.isEmpty else { return }
        attachments[chat.chatID] = []
        setDraft("", of: chat.chatID)
        lastError = nil
        // The owner may have begun the next prompt while this one was on
        // its way. Both texts stay, apart, and the notice says so: neither
        // is lost, and they are not sent as one by surprise (review finding 12).
        let giveBack: @MainActor (_ reason: String) -> Void = { [weak self] reason in
            guard let self else { return }
            let since = self.draft(of: chat.chatID)
            let both = !text.isEmpty && !since.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            if both {
                self.setDraft(text + "\n\n" + since, of: chat.chatID)
            } else if !text.isEmpty {
                self.setDraft(text, of: chat.chatID)
            }
            self.attachments[chat.chatID] = files + (self.attachments[chat.chatID] ?? [])
            self.fail("The prompt was not sent", both ? "\(reason). It is back in the box, above your new text" : reason)
        }
        guard let model, model.chatID == chat.chatID else {
            Task { giveBack("no connection to this host") }
            return
        }
        Task {
            // The prompt shows as "Sending" a moment later, before the host answers.
            let showSending = Task {
                await Task.yield()
                if self.model === model { self.stateChanged(from: self.shellKey()) }
            }
            do {
                try await model.send(blocks)
                for file in files { self.uploaded[file.id] = nil }
            } catch {
                giveBack(Self.text(of: error))
            }
            await showSending.value
            if self.model === model { self.stateChanged(from: self.shellKey()) }
        }
        renderPane()
    }

    // MARK: - Attachments

    static let tooLargeText = "Larger than \(Limits.attachmentMaxBytes / 1_048_576) MB"

    /// Files from the picker, a paste or a drop, for the chat on the screen.
    public func attach(files: [URL]) {
        guard let shown else { return }
        for file in files { attach(file: file, to: shown) }
    }

    private func pastedName(in chatID: String) -> String {
        let count = (attachments[chatID] ?? []).filter { $0.name.hasPrefix("Pasted image") }.count
        return count == 0 ? "Pasted image.png" : "Pasted image \(count + 1).png"
    }

    private func attach(file: URL, to chat: ShownChat) {
        let name = file.lastPathComponent
        let mediaType = AttachmentUpload.mediaType(forFileName: name)
        let values = try? file.resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey])
        let id = PitwallID.make()
        var chip = ComposerAttachment(
            id: id, name: name, bytes: UInt64(max(0, values?.fileSize ?? 0)), isImage: mediaType.hasPrefix("image/"), state: .uploading(0))
        if values?.isDirectory == true {
            chip.state = .failed("A folder cannot be attached")
        } else if let size = values?.fileSize, size > Limits.attachmentMaxBytes {
            // A file that is too large is never read.
            chip.state = .failed(Self.tooLargeText)
        }
        attachments[chat.chatID, default: []].append(chip)
        renderPane()
        guard case .uploading = chip.state else { return }
        uploads[id] = Task {
            let read = await Task.detached { Result { try Data(contentsOf: file, options: .mappedIfSafe) } }.value
            guard !Task.isCancelled else { return }
            switch read {
            case .success(let data):
                self.change(id, in: chat.chatID) { $0.bytes = UInt64(data.count) }
                await self.upload(data, id: id, name: name, mediaType: mediaType, to: chat)
            case .failure(let error):
                self.change(id, in: chat.chatID) { $0.state = .failed("Not read: \(error.localizedDescription)") }
            }
        }
    }

    private func attach(_ data: Data, name: String, mediaType: String, to chat: ShownChat) {
        let id = PitwallID.make()
        attachments[chat.chatID, default: []].append(
            ComposerAttachment(id: id, name: name, bytes: UInt64(data.count), isImage: mediaType.hasPrefix("image/"), state: .uploading(0)))
        renderPane()
        uploads[id] = Task { await self.upload(data, id: id, name: name, mediaType: mediaType, to: chat) }
    }

    private func upload(_ data: Data, id: String, name: String, mediaType: String, to chat: ShownChat) async {
        guard data.count <= Limits.attachmentMaxBytes else {
            change(id, in: chat.chatID) { $0.state = .failed(Self.tooLargeText) }
            return
        }
        guard let connection = connection(chat.hostID) else {
            change(id, in: chat.chatID) { $0.state = .failed("No connection") }
            return
        }
        do {
            let attachment = try await AttachmentUpload.send(
                data, name: name, mediaType: mediaType, workspaceID: chat.workspaceID,
                through: { try await connection.uploadAttachment($0) },
                progress: { [weak self] share in
                    Task { @MainActor in
                        self?.change(id, in: chat.chatID) { chip in
                            // `complete` sets the chip, not the last share.
                            if case .uploading = chip.state, share < 1 { chip.state = .uploading(share) }
                        }
                    }
                })
            guard !Task.isCancelled else { return }
            uploaded[id] = attachment
            change(id, in: chat.chatID) { $0.state = .ready(path: attachment.path) }
        } catch {
            guard !Task.isCancelled else { return }
            let text = Self.text(of: error)
            change(id, in: chat.chatID) { $0.state = .failed(text) }
            notice("\(name) was not uploaded: \(text)")
        }
        uploads[id] = nil
    }

    private func change(_ id: String, in chatID: String, _ change: (inout ComposerAttachment) -> Void) {
        guard let index = attachments[chatID]?.firstIndex(where: { $0.id == id }) else { return }
        guard var chip = attachments[chatID]?[index] else { return }
        change(&chip)
        attachments[chatID]?[index] = chip
        if shown?.chatID == chatID { renderPane() }
    }

    // MARK: - Commands and their errors

    static func text(of error: any Error) -> String {
        switch error {
        case let error as CommandError: error.message
        case let error as AttachmentUploadError:
            switch error {
            case .tooLarge: tooLargeText
            case .noProgress: "The host does not take this file"
            case .noPath: "The host gave no path"
            }
        default: "\(error)"
        }
    }

    /// Sends a command of the chat on the screen. An error of the host
    /// shows above the composer, with its text.
    func command(_ what: String, onHost hostID: String, _ run: @escaping @Sendable (Connection) async throws -> Void) {
        guard let connection = connection(hostID) else {
            fail(what, "no connection to this host")
            return
        }
        Task {
            do {
                try await run(connection)
            } catch {
                self.fail(what, error)
            }
        }
    }

    /// A notice of the app that is not about this chat (a host that does
    /// not answer): the same line above the composer, so the owner sees it.
    func showNotice(_ text: String) {
        lastError = text
        if shown != nil { renderPane() }
    }

    func fail(_ what: String, _ error: any Error) {
        fail(what, Self.text(of: error))
    }

    func fail(_ what: String, _ message: String) {
        let text = "\(what): \(message)"
        lastError = text
        notice(text)
        if shown != nil { renderPane() }
    }
}
