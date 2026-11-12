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
    private let shell: FocusShellView
    /// Where the selected chat, the seen position and the draft of each chat
    /// are kept. `nil`: only in memory (the fixture mode).
    private let defaults: UserDefaults?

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
    /// The message that "Restore to here" asks about.
    private var restoring: (chat: ShownChat, n: UInt32)?
    /// The last error of a command of the chat on the screen.
    public private(set) var lastError: String?
    /// The rows of the list are older than the state.
    private var rowsAreStale = true
    /// `watchChat` and `unwatchChat` go to the connection in their order.
    private var watching: Task<Void, Never>?
    /// The chat on the screen is a new one: its composer gets the keyboard.
    private var wantsKeyboard = false

    private let header = ChatHeaderView()
    private let pane = ChatPaneView()
    private var overlay: SheetOverlay?
    private var keyMonitor: Any?
    private var keyObserver: (any NSObjectProtocol)?

    public init(shell: FocusShellView, defaults: UserDefaults?) {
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

    private func record(of chat: ShownChat) -> PWChat? {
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
            shell.setHeaderCenter(nil)
            shell.setChat(nil)
            renderSheet()
            return
        }
        let chats = chats(ofWorkspace: selection.workspace.workspaceID, onHost: selection.hostID)
        // A workspace that is not ready has no agent yet: no "+".
        if chats.isEmpty && selection.workspace.state != .ready {
            shell.setHeaderCenter(nil)
        } else {
            let tabs = chats.map { ChatTab(id: $0.chatID, title: $0.title, dot: dot(of: $0)) }
            if header.tabs.tabs != tabs { header.tabs.tabs = tabs }
            if header.tabs.selectedID != shown?.chatID { header.tabs.selectedID = shown?.chatID }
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
    private func renderPane() {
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
        if rowsAreStale {
            rowsAreStale = false
            list.setRows(ChatRows.make(state, timeZone: timeZone, locale: locale), hasOlder: state.hasOlder && model != nil)
        }
        // The list draws at the next display frame. With no window on the
        // screen (a screenshot, a test) there is no frame.
        pane.applyOffScreen()

        var composer = ComposerModel()
        composer.draft = draft(of: shown.chatID)
        composer.modelID = record.model
        composer.effort = record.effort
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
    }

    private func renderSheet() {
        guard restoring != nil else {
            if overlay != nil {
                overlay = nil
                shell.setSheet(nil)
                focusComposer()
            }
            return
        }
        guard overlay == nil else { return }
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
    public var hasSheet: Bool { restoring != nil }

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
        if case .streamFailed(let chatID, _, let message) = event {
            if chatID == shown.chatID { fail("The stream of this chat stopped", message) }
            return
        }
        let before = shellKey()
        model.receive(event)
        stateChanged(from: before)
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
        }
    }

    private func select(_ chatID: String, inWorkspace workspaceID: String) {
        selected[workspaceID] = chatID
        defaults?.set(chatID, forKey: Self.selectedKey(workspaceID))
    }

    /// "+": a new chat with the defaults of the host, selected. Returns its
    /// ID, or `nil` when the host refused: the notice says why.
    @discardableResult
    public func newChat(inWorkspace workspaceID: String, onHost hostID: String) async -> String? {
        guard let connection = connection(hostID) else {
            fail("No chat was made", "no connection to this host")
            return nil
        }
        do {
            let chat = try await connection.createChat(workspaceID: workspaceID)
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

    private func rename(_ chatID: String, to title: String) {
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
        }
    }

    /// "Allow" or "Deny" of an approval of the chat on the screen.
    public func answer(_ requestID: String, allow: Bool) {
        guard let shown else { return }
        command("The answer was not sent", onHost: shown.hostID) {
            try await $0.answerApproval(requestID, in: shown.chatID, decision: allow ? .allowOnce : .deny)
        }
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
        answer(approval.id, allow: isReturn)
        return true
    }

    // MARK: - Restore

    /// "Restore" of the question.
    public func confirmRestore() {
        guard let (chat, n) = restoring else { return }
        restoring = nil
        renderSheet()
        command("The files were not restored", onHost: chat.hostID) {
            _ = try await $0.restoreCheckpoint(workspaceID: chat.workspaceID, n: n, chatID: chat.chatID)
        }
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
    /// time each second.
    private func saveDrafts() {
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
            command("The model was not changed", onHost: shown.hostID) { _ = try await $0.updateChat(chatID, model: id) }
        case .pickEffort(let id):
            command("The effort was not changed", onHost: shown.hostID) { _ = try await $0.updateChat(chatID, effort: id) }
        case .pickAccount:
            // Card A35 (lead) shows the confirmation and sends the change.
            break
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

    /// The prompt of the composer: its text, then one block for each
    /// attachment that is ready. The draft and the chips are cleared. When
    /// the host refuses, they come back.
    private func sendPrompt(_ text: String, to chat: ShownChat) {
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
        let giveBack: @MainActor () -> Void = { [weak self] in
            guard let self else { return }
            if (self.drafts[chat.chatID] ?? "").isEmpty { self.setDraft(text, of: chat.chatID) }
            self.attachments[chat.chatID] = files + (self.attachments[chat.chatID] ?? [])
        }
        guard let model, model.chatID == chat.chatID else {
            Task {
                giveBack()
                self.fail("The prompt was not sent", "no connection to this host")
            }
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
                giveBack()
                self.fail("The prompt was not sent", error)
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

    private static func text(of error: any Error) -> String {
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
    private func command(_ what: String, onHost hostID: String, _ run: @escaping @Sendable (Connection) async throws -> Void) {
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

    private func fail(_ what: String, _ error: any Error) {
        fail(what, Self.text(of: error))
    }

    private func fail(_ what: String, _ message: String) {
        let text = "\(what): \(message)"
        lastError = text
        notice(text)
        if shown != nil { renderPane() }
    }
}
