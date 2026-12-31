import AppKit
import BastionKit
import os

// Card A23 (lead). The chat of the selected workspace joined to its host:
// which chat shows, its tabs and its state dots, the list and the composer
// with their actions, the attachments, the approvals and "Restore to here".
// `AppModel` owns one controller and gives it the hosts. The fixture mode
// gives it sample chats. CONTRACTS-3.md sections 7, 8, 10, 11 and 15.
// Card A924: a pane for each chat in front of a group of the dock, and the
// chat in front among them (`ChatPanes.swift`).

private let fullLogLogger = Logger(subsystem: "bastion", category: "chat.fullLog")

/// The chat that the window shows.
public struct ShownChat: Equatable, Sendable {
    public var hostID: String
    public var workspaceID: String
    public var chatID: String

    fileprivate var attachmentKey: ChatKey { ChatKey(hostID: hostID, chatID: chatID) }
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
    /// A ready connection can still be waiting for its first list of chats.
    var hasHostSnapshot: @MainActor (String) -> Bool = { _ in true }
    /// Called after a change that the shell model shows (a dot, the tabs):
    /// the owner draws the shell again and calls `render`.
    var changed: @MainActor () -> Void = {}
    /// Every error of a chat command, for the log of the app.
    var notice: @MainActor (String) -> Void = { _ in }
    /// True while a sheet of another owner is over the window.
    var otherSheetIsOpen: @MainActor () -> Bool = { false }
    /// Card A935. The name of the record whose `Welcome.host_id` is
    /// `hostID`: where a workspace moves or moved (`moved_to_host_id`).
    /// `nil`: no record has it.
    var nameOfHostID: @MainActor (_ hostID: String) -> String? = { _ in nil }
    /// Card A951. The values of the Settings' Chat page that a new chat
    /// starts with ("Model", "Effort"). A test gives a store of its own.
    var chatSettings: ChatSettings = .shared
    var projectDefaultsApp: @MainActor () -> AppModel? = { SettingsWindowController.app }

    /// True while the owner looks at the window. A test sets its own.
    public var windowIsKey: @MainActor () -> Bool = { false }
    /// A chat that is not from a host: the fixture mode.
    public var sampleState: @MainActor (String) -> ChatState? = { _ in nil }
    /// For the times of the rows. The fixture mode pins them.
    public var timeZone = TimeZone.current
    public var locale = Locale.current
    /// Opens a link of the chat. Only `http`, `https` and `mailto` come here.
    public var openLink: @MainActor (URL) -> Void = { NSWorkspace.shared.open($0) }
    weak var fileReview: ReviewController?
    /// Asks the owner for files to attach, and calls back with them.
    public var chooseFiles: @MainActor (@escaping @MainActor ([URL]) -> Void) -> Void = { _ in }

    // MARK: Part 5 (card A42)

    /// What the controller keeps for part 5 (`ChatAgents.swift`).
    var part5 = AgentWiring()
    /// Part 28. The mic of the composers (`ChatDictation.swift`).
    var mic = ChatMic()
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
    /// Card A1201. "MCP servers…" of the cause of a slow start: the Agents
    /// page of Settings for that host, at its servers. `nil`: the Agents
    /// page (`openAgentsSheet`).
    var openServers: (@MainActor (_ hostID: String) -> Void)?
    /// Card A1205. How "Full log" of a start reaches the hosts: the app's, as
    /// the page "Files and logs" reaches them. `nil`: no host is asked, and
    /// the link says "No log for this start".
    var logFiles: FilesSource?
    /// Card A1205. Where "Full log" opens a file: a debug file opens in the
    /// app's read-only window, redacted, on every host. A test gives its own.
    var logActions = FilesActions()

    // MARK: State

    /// The chat in front (card A924): the one whose pane has the keyboard,
    /// else the one whose tab the owner used last. The app's commands, the
    /// keys of an approval and the composer's menus act on it.
    public private(set) var shown: ShownChat?
    /// Card A924. A pane for each chat in front of a group, by chat ID: the
    /// chat in front, and each other chat of its workspace whose tab is in
    /// front of a group (`ChatPanes.swift`).
    var slots: [String: ChatPaneSlot] = [:]
    /// The panes that no chat holds now, for the next chat that comes in front.
    var spares: [ChatPaneView] = []
    /// The chat in front, from its stream. `nil` with no connection.
    public var model: ChatModel? { frontSlot?.model }
    /// The selected chat of each workspace.
    private var selected: [String: String] = [:]
    /// An explicit choice, even of the same chat, takes precedence over a
    /// file that was in front when the owner left this workspace.
    private(set) var chatChoices: [String: UUID] = [:]
    /// A chat that this app just made, until its host lists it.
    private var made: [ChatKey: BNChat] = [:]
    private var firstChats = Set<ChatKey>()
    private var expanded: [String: Set<String>] = [:]
    private var fullChiefTranscripts = Set<ChatKey>()
    private var drafts: [String: String] = [:]
    private var unsavedDrafts: Set<String> = []
    private var draftSaver: Task<Void, Never>?
    private var seen: [ChatKey: UInt64] = [:]
    /// Fix wave "mac", item 3. The seen positions not written yet, and when
    /// each chat's was written last: a streamed answer moves it at each event.
    private var unsavedSeen: Set<ChatKey> = []
    private var seenWritten: [ChatKey: ContinuousClock.Instant] = [:]
    private var seenSaver: Task<Void, Never>?
    /// Fix wave "mac", item 2. While one event of a chat's stream is handled,
    /// the chats of each workspace, by "host/workspace": a streamed delta
    /// asked for them about six times, each a filter and a sort of every chat
    /// of the host. `nil` outside such a pass.
    private var passChats: [String: [BNChat]]?
    private var passHosts: [WorkHost]?
    // Text drafts follow a moved chat. Its uploaded files belong to just one Mac.
    private var attachments: [ChatKey: [ComposerAttachment]] = [:]
    private var sendingFiles: [ChatKey: Set<String>] = [:]
    /// The block of each attachment that is on its host.
    private var uploaded: [String: BNAttachment] = [:]
    private var uploads: [String: Task<Void, Never>] = [:]
    private var dataTargets: [String: (target: DataAgentTarget, generation: Int)] = [:]
    private var dataRevision: [ChatKey: UUID] = [:]
    private var pendingDataModel: [ChatKey: (id: UUID, model: String)] = [:]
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
    /// Called at the end of a turn that edited files, with the workspace.
    var turnEdited: @MainActor (_ hostID: String, _ workspaceID: String) -> Void = { _, _ in }
    /// For the limit line. The fixture mode pins it.
    public var now: @MainActor () -> Date = { Date() }
    /// The message that "Restore to here" asks about.
    private var restoring: (chat: ShownChat, n: UInt32)?
    /// The last error of a command of the chat in front.
    public var lastError: String? { frontSlot?.lastError }
    /// Card A1704b. The machines that do not answer now, each with the state
    /// of its button, as the owner gives them at each render
    /// (`showUnanswered`).
    private(set) var unanswered: [String: UnansweredNotice] = [:]
    /// Card A1704b. What "Connect again" of such a line does: what the item
    /// of the host chip's menu does.
    private(set) var connectAgain: @MainActor (String) -> Void = { _ in }
    /// `watchChat` and `unwatchChat` go to the connection in their order.
    private var watching: Task<Void, Never>?
    /// The chat in front is a new one: its composer gets the keyboard.
    private var wantsKeyboard = false
    /// Card A924. True while the panes are drawn and placed; a change of
    /// the chats in front that comes then (`frontChanged`) is kept for the
    /// end of it.
    var rendering = false
    var frontIsStale = false
    /// Card A924. The chat beside whose tab the tab of a chat that this
    /// controller put in front by itself opens, when that tab was closed:
    /// the chat in front before, or the chat whose link was used.
    var bringNear: String?
    private var keyboardObservation: NSKeyValueObservation?
    /// Card A1201. The intervals of the prompts that this app sent and whose
    /// end did not come yet, by `prompt_id` (`ChatSignposts`).
    var signposts: [String: ChatSignposts.Prompt] = [:]

    /// Card A3002. What the strips and the level chips of this controller
    /// keep of the owner's clicks, his edits of Chief's drafts and the levels
    /// on their way (`Chief/ChatChief.swift`).
    let chief = ChatChiefState()
    /// Card A3002. Sends one of the commands of part 30 to a host; `done`
    /// gets its answer on the main actor. `nil`: the window's own way
    /// (`DockWindowController.sendChief`, which the fixture's Chief answers),
    /// else the host's connection. A test gives its own.
    var sendChief: (@MainActor (_ command: BNCommand.OneOf_Body, _ hostID: String, _ done: @escaping @MainActor (DashboardCommands.Answer) -> Void) -> Void)?
    /// Card A3002. The clock of a host minus the clock of this Mac, in
    /// seconds: the ring of a held action counts on the host's clock
    /// (`runs_at_ms`). 0 until the app gives the offset of the host's welcome.
    var hostClockOffset: @MainActor (_ hostID: String) -> TimeInterval = { _ in 0 }

    let header = ChatHeaderView()
    /// Card A966. The chats that wait on the owner, followed with no pane (`ChatFollow`).
    let follows = ChatFollows()
    /// Card A962d. False for a sample's controller (the tour's): it has no host to follow chats on, and looks up
    /// no connection for that.
    var followsInBackground = true
    /// True in the app: a chat that leaves the front stays followed for a while (`recentMax`). A controller with no
    /// app lets it go at once.
    var keepsRecent = false
    /// The first pane. Before any chat is in front, the pane that the
    /// first one takes.
    let idlePane = ChatPaneView()
    /// The pane of the chat in front; with none, the pane that the next
    /// chat in front takes.
    var pane: ChatPaneView { frontSlot?.pane ?? spares.last ?? idlePane }
    var overlay: SheetOverlay?
    nonisolated(unsafe) private var keyMonitor: Any?
    nonisolated(unsafe) private var mouseMonitor: Any?
    private var keyObserver: (any NSObjectProtocol)?

    // The lead, A924: the monitors go with the controller (the tests make
    // hundreds of controllers; a monitor left behind is called for every
    // key and click after).
    deinit {
        for monitor in [keyMonitor, mouseMonitor].compactMap({ $0 }) { NSEvent.removeMonitor(monitor) }
    }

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
        wire(idlePane)
        spares = [idlePane]
    }

    // MARK: - Which chat shows

    /// The chats of a workspace, in the order of `created_ms`.
    public func chats(ofWorkspace workspaceID: String, onHost hostID: String) -> [BNChat] {
        let key = hostID + "/" + workspaceID
        if let known = passChats?[key] { return known }
        let listed = work(ofHost: hostID)?.chats(ofWorkspace: workspaceID) ?? []
        let sorted = orderedChats(includingMade(listed, onHost: hostID, workspaceID: workspaceID))
        passChats?[key] = sorted
        return sorted
    }

    /// A rail or sidebar visits every workspace. Group this snapshot once instead of filtering it for every row.
    func chatsByWorkspace(_ listed: [BNChat], onHost hostID: String) -> [String: [BNChat]] {
        let chats = includingMade(listed, onHost: hostID, workspaceID: nil)
        return Dictionary(grouping: chats, by: \.workspaceID).mapValues { orderedChats($0) }
    }

    /// A create reply can reach this Mac before the host lists the new chat.
    private func includingMade(_ listed: [BNChat], onHost hostID: String, workspaceID: String?) -> [BNChat] {
        guard !made.isEmpty else { return listed }
        var chats = listed
        for chat in listed { made[ChatKey(hostID: hostID, chatID: chat.chatID)] = nil }
        for (key, chat) in made where key.hostID == hostID && (workspaceID == nil || chat.workspaceID == workspaceID) {
            chats.append(chat)
        }
        return chats
    }

    private func orderedChats(_ chats: [BNChat]) -> [BNChat] {
        chats.sorted { ($0.createdMs, $0.chatID) < ($1.createdMs, $1.chatID) }
    }

    /// Runs `body` as one pass over a stream event: the hosts' chats are read
    /// once in it. Nothing in a pass changes them: they come from the `host`
    /// stream, which is handled outside.
    private func inOnePass<T>(_ body: () -> T) -> T {
        guard passChats == nil else { return body() }
        passChats = [:]
        passHosts = hosts()
        defer {
            passChats = nil
            passHosts = nil
        }
        return body()
    }

    /// The hosts: in a pass over a stream event, as they were at its start.
    func currentHosts() -> [WorkHost] { passHosts ?? hosts() }

    func workHost(_ hostID: String) -> WorkHost? {
        currentHosts().first { $0.chip.id == hostID }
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

    /// Follows the selection: the chat in front is the selected chat of
    /// the workspace. Card A924: then each chat in front of a group has a
    /// pane and is watched, and each other one is let go (`syncSlots`).
    /// The chats on the screen count as seen.
    public func follow() {
        let next = target()
        if next != shown {
            // Card A3002 (10.3 rule 2): a change of chat, or of host, ends an edit of a draft of Chief: the draft
            // stays, and the box of the chat where it began gets back what the owner had typed.
            endChiefEdits(except: next)
            saveDrafts()
            // A tab that this brings in front opens beside the chat in front before.
            if bringNear == nil { bringNear = shown?.chatID }
            shown = next
            header.endRename(commit: false)
            // A chat that comes in front takes the keyboard, unless the owner put it there.
            wantsKeyboard = next != nil && !paneHasKeyboard(next)
        }
        syncSlots()
        markSeen()
        syncFollows()
    }

    func inOrder(_ work: @escaping @Sendable () async -> Void) {
        let before = watching
        watching = Task {
            await before?.value
            await work()
        }
    }

    /// The state of a chat that this app holds: of a chat with a pane
    /// from its stream, or a sample of the fixture mode.
    private func state(of chatID: String, onHost hostID: String) -> ChatState? {
        let slot = slots[chatID]
        if let slot, slot.chat.hostID != hostID { return nil }
        if let sample = sampleState(chatID), slot != nil || soleOwner(of: chatID) == hostID { return sample }
        // Before the first reset of its stream the state says nothing.
        if let state = slot?.model?.state, state.chat.chatID == chatID { return state }
        return nil
    }

    /// The state of the chat in front. Empty until its stream starts.
    public var state: ChatState {
        guard let shown else { return ChatState() }
        return state(in: shown)
    }

    /// The state of a chat with a pane. Empty until its stream starts.
    func state(in chat: ShownChat) -> ChatState {
        if let sample = sampleState(chat.chatID) { return sample }
        // Card A966: by host and chat; a chat with no pane may be followed.
        if let slot = slots[chat.chatID], slot.chat.hostID == chat.hostID, let model = slot.model { return model.state }
        return followedState(chat) ?? ChatState()
    }

    // MARK: - Seen, and the dots

    private static func selectedKey(_ workspaceID: String) -> String { "bastion.chat.selected.\(workspaceID)" }
    private static func seenKey(_ chatID: String) -> String { "bastion.chat.seen.\(chatID)" }
    private static func seenHostsKey(_ chatID: String) -> String { "bastion.chat.seenByHost.\(chatID)" }
    private static func draftKey(_ chatID: String) -> String { "bastion.chat.draft.\(chatID)" }

    private var listingsKnown: Bool {
        let hosts = currentHosts()
        return hosts.count == 1 || (!hosts.isEmpty && hosts.allSatisfy { isReady($0.chip.id) && hasHostSnapshot($0.chip.id) })
    }

    private func soleOwner(of chatID: String, matching record: BNChat? = nil, excluding removed: String? = nil) -> String? {
        var owner: String?
        for host in currentHosts() where host.chip.id != removed {
            for chat in host.work.chats where chat.chatID == chatID && (record == nil || record == chat) {
                guard owner == nil, !host.chip.id.isEmpty else { return nil }
                owner = host.chip.id
            }
        }
        return owner
    }

    private func seenSeq(_ key: ChatKey) -> UInt64 {
        if let known = seen[key] { return known }
        let scoped = Self.seenHostsKey(key.chatID)
        var positions = defaults?.dictionary(forKey: scoped)
        if positions == nil, let legacy = defaults?.integer(forKey: Self.seenKey(key.chatID)), legacy > 0 {
            // A second Mac may list the same ID. Retry after its snapshot instead of caching a guess.
            guard listingsKnown else { return 0 }
            // Claim the old integer once. An empty record quarantines an ambiguous read even after a host leaves.
            positions = soleOwner(of: key.chatID).map { [$0: legacy] } ?? [:]
            defaults?.set(positions, forKey: scoped)
        }
        let value = UInt64(max(0, positions?[key.hostID] as? Int ?? 0))
        seen[key] = value
        return value
    }

    /// The chats on the screen while the window is key: the owner saw
    /// the newest event of each (card A924: of each chat with a pane).
    func markSeen() {
        guard windowIsKey() else { return }
        for slot in slots.values { markSeen(slot.chat) }
    }

    private func markSeen(_ chat: ShownChat) {
        let newest = max(record(of: chat)?.lastSeq ?? 0, state(of: chat.chatID, onHost: chat.hostID)?.lastSeq ?? 0)
        advanceSeen(ChatKey(hostID: chat.hostID, chatID: chat.chatID), through: newest)
    }

    private func advanceSeen(_ key: ChatKey, through newest: UInt64) {
        guard newest > seenSeq(key) else { return }
        seen[key] = newest
        storeSeen(key)
    }

    struct UnreadPosition: Equatable {
        let chat: String
        let created: UInt64
        let sequence: UInt64
    }

    func unreadPositions(in selected: WorkSelection) -> [UnreadPosition] {
        let hosts = currentHosts()
        let host = selected.hostID, workspace = selected.workspace.workspaceID
        guard selection() == selected, isReady(host), selected.workspace.state == .ready,
              !host.isEmpty, !workspace.isEmpty, let project = selected.project, !project.chief,
              !project.projectID.isEmpty, project.projectID == selected.workspace.projectID,
              let work = hosts.first(where: { $0.chip.id == host })?.work,
              hosts.filter({ $0.chip.id == host }).count == 1,
              work.projects.filter({ $0.projectID == project.projectID }) == [project],
              work.workspaces.filter({ $0.workspaceID == workspace }) == [selected.workspace] else { return [] }
        var positions: [UnreadPosition] = []
        for chat in work.chats where chat.workspaceID == workspace {
            let id = chat.chatID
            guard !id.isEmpty, !Self.waitsOnOwner(chat),
                  AgentDot.of(chat: chat, seenSeq: seenSeq(ChatKey(hostID: host, chatID: id)),
                              lastTurnFailed: chat.hasLastTurn && chat.lastTurn.status == .failed) == .unread,
                  dot(of: chat, onHost: host) == .unread, !isBehind(ofChat: id, onHost: host) else { continue }
            if let held = heldState(ofChat: id, onHost: host) {
                guard held.chat.chatID == id, held.chat.workspaceID == workspace, held.chat.createdMs == chat.createdMs,
                      held.approvals.isEmpty, held.lastSeq == chat.lastSeq, held.sessionState == chat.state
                else { continue }
            }
            positions.append(UnreadPosition(chat: id, created: chat.createdMs, sequence: chat.lastSeq))
        }
        guard !positions.isEmpty else { return [] }
        // The bulk command still requires an unambiguous list of offered chats.
        var ids = Set(positions.map(\.chat))
        guard ids.count == positions.count else { return [] }
        let unread = ids
        for other in hosts {
            for chat in other.work.chats where unread.contains(chat.chatID) {
                guard ids.remove(chat.chatID) != nil else { return [] }
            }
        }
        return positions
    }

    func markWorkspaceRead(_ selected: WorkSelection, positions: [UnreadPosition]) {
        guard !positions.isEmpty, unreadPositions(in: selected) == positions else { return }
        for position in positions { advanceSeen(ChatKey(hostID: selected.hostID, chatID: position.chat), through: position.sequence) }
        changed()
    }

    /// Writes the seen position of a chat at once when it was not written in
    /// the last `saveInterval`, else with the others at the end of it.
    private func storeSeen(_ key: ChatKey) {
        let now = ContinuousClock.now
        guard let last = seenWritten[key], now - last < Self.saveInterval else {
            unsavedSeen.remove(key)
            writeSeen(key, at: now)
            return
        }
        unsavedSeen.insert(key)
        guard seenSaver == nil else { return }
        seenSaver = Task { [weak self] in
            try? await Task.sleep(for: Self.saveInterval)
            guard !Task.isCancelled else { return }
            self?.saveSeen()
        }
    }

    /// Writes the seen positions that changed. The app calls it when it
    /// stops, as `saveDrafts`.
    func saveSeen() {
        seenSaver?.cancel()
        seenSaver = nil
        let now = ContinuousClock.now
        for key in unsavedSeen { writeSeen(key, at: now) }
        unsavedSeen = []
    }

    private func writeSeen(_ key: ChatKey, at now: ContinuousClock.Instant) {
        guard let value = seen[key], let defaults else { return }
        let scoped = Self.seenHostsKey(key.chatID)
        var positions = defaults.dictionary(forKey: scoped) ?? [:]
        positions[key.hostID] = Int(clamping: value)
        defaults.set(positions, forKey: scoped)
        if listingsKnown, soleOwner(of: key.chatID) == key.hostID {
            defaults.set(Int(clamping: value), forKey: Self.seenKey(key.chatID))
        }
        seenWritten[key] = now
    }

    /// A move can finish before its destination rows arrive. Never provision a cursor for an unknown chat.
    func moveReadPositions(in workspaceID: String, from source: String, to target: String) {
        let hosts = currentHosts()
        guard source != target, !source.isEmpty, !target.isEmpty, !workspaceID.isEmpty,
              isReady(source), isReady(target), hasHostSnapshot(source), hasHostSnapshot(target),
              hosts.count(where: { $0.chip.id == source || $0.chip.id == target }) == 2,
              let from = hosts.first(where: { $0.chip.id == source })?.work,
              let to = hosts.first(where: { $0.chip.id == target })?.work else { return }
        let sources = from.workspaces.filter { $0.workspaceID == workspaceID }
        let destinations = to.workspaces.filter { $0.workspaceID == workspaceID }
        guard sources.count == 1, let original = sources.first, original.createdMs > 0,
              destinations.count == 1, let destination = destinations.first, destination.createdMs == original.createdMs,
              original.workspaceID.utf8.elementsEqual(workspaceID.utf8), destination.workspaceID.utf8.elementsEqual(workspaceID.utf8)
        else { return }
        for chat in from.chats where chat.workspaceID == workspaceID && !chat.chatID.isEmpty {
            let copies = to.chats.filter { $0.chatID == chat.chatID }
            guard from.chats.count(where: { $0.chatID == chat.chatID }) == 1, chat.createdMs > 0,
                  copies.count == 1, let copy = copies.first, copy.createdMs == chat.createdMs,
                  copy.chatID.utf8.elementsEqual(chat.chatID.utf8), chat.workspaceID.utf8.elementsEqual(workspaceID.utf8),
                  copy.workspaceID.utf8.elementsEqual(workspaceID.utf8)
            else { continue }
            let position = seenSeq(ChatKey(hostID: source, chatID: chat.chatID))
            guard position > 0 else { continue }
            advanceSeen(ChatKey(hostID: target, chatID: chat.chatID), through: min(position, copy.lastSeq))
        }
    }

    /// How often a draft and a seen position are written at most, for each chat.
    static let saveInterval: Duration = .seconds(1)

    func record(of chat: ShownChat) -> BNChat? {
        chats(ofWorkspace: chat.workspaceID, onHost: chat.hostID).first { $0.chatID == chat.chatID }
    }

    /// The dot of one chat. For a chat whose state this app holds, the
    /// state is newer than the record of the host list, and it knows if the
    /// last turn failed.
    public func dot(of chat: BNChat) -> AgentDot {
        guard let owner = soleOwner(of: chat.chatID, matching: chat) else {
            return AgentDot.of(chat: chat, seenSeq: 0, lastTurnFailed: false)
        }
        return dot(of: chat, onHost: owner)
    }

    func dot(of chat: BNChat, onHost hostID: String) -> AgentDot {
        var chat = chat
        var failed = false
        // While its history replays, the state walks through the turns of before: the record says what is true now.
        if let state = state(of: chat.chatID, onHost: hostID), !replays(ofChat: chat.chatID, onHost: hostID) {
            chat.state = state.sessionState
            chat.lastSeq = max(chat.lastSeq, state.lastSeq)
            chat.pendingApprovals = UInt32(clamping: state.approvals.count)
            // The last turn, from the end: a dot is asked at each streamed event.
            for entry in state.entries.reversed() {
                guard case .turn(let turn) = entry.body else { continue }
                failed = turn.status == .failed
                break
            }
        }
        return AgentDot.of(chat: chat, seenSeq: seenSeq(ChatKey(hostID: hostID, chatID: chat.chatID)), lastTurnFailed: failed)
    }

    /// The dot of a workspace: of all its chats.
    public func dot(ofWorkspace workspaceID: String, onHost hostID: String) -> AgentDot {
        AgentDot.of(workspace: chats(ofWorkspace: workspaceID, onHost: hostID).map { dot(of: $0, onHost: hostID) })
    }

    /// Every chat in the order of the rail, with its dot: the hosts in
    /// their order, the workspaces of each from the top of its list down,
    /// the chats of each in the order of their tabs. For the notifications,
    /// "Next Unread" and the count of the rail (CONTRACTS-6.md section 8).
    public func railDots() -> [ChatDotInfo] {
        railDots { _ in true }
    }

    private func railDots(including include: (ShownChat) -> Bool) -> [ChatDotInfo] {
        var out: [ChatDotInfo] = []
        for host in currentHosts() {
            // An archived workspace is not in the rail: its chats do not count.
            let rows = WorkspaceList.sections(WorkController.active(host.work)).flatMap(\.projects).flatMap(\.rows)
            let chats = chatsByWorkspace(host.work.chats, onHost: host.chip.id)
            for row in rows {
                for chat in chats[row.id] ?? [] {
                    guard include(ShownChat(hostID: host.chip.id, workspaceID: row.id, chatID: chat.chatID)) else { continue }
                    // The tool of the oldest approval: known for the chats on the screen.
                    let tool = slots[chat.chatID] != nil ? (state(of: chat.chatID, onHost: host.chip.id)?.approvals.first?.request.toolName ?? "") : ""
                    out.append(
                        ChatDotInfo(
                            id: chat.chatID, workspaceID: row.id, workspaceName: row.name, chatTitle: chat.title, dot: dot(of: chat, onHost: host.chip.id),
                            approvalTool: tool))
                }
            }
        }
        return out
    }

    /// A notification carries no host. Count even offline and archived copies
    /// when deciding whether the raw chat ID identifies only one chat.
    private func chatDestinations() -> [String: ShownChat] {
        let hosts = currentHosts()
        var listed = Set<String>()
        var targets: [String: ShownChat] = [:]
        for host in hosts {
            let id = host.chip.id
            let ready = !id.isEmpty && isReady(id) && hasHostSnapshot(id) && hosts.count(where: { $0.chip.id == id }) == 1
            let workspaces = Dictionary(grouping: host.work.workspaces, by: \.workspaceID).compactMapValues { rows -> BNWorkspace? in
                guard ready, rows.count == 1, let workspace = rows.first, !workspace.workspaceID.isEmpty,
                      workspace.state == .ready, workspace.archivedMs == 0, !host.work.isChiefWorkspace(workspace.workspaceID)
                else { return nil }
                return workspace
            }
            for chat in host.work.chats {
                guard listed.insert(chat.chatID).inserted else {
                    targets[chat.chatID] = nil
                    continue
                }
                guard !chat.chatID.isEmpty, let workspace = workspaces[chat.workspaceID],
                      workspace.workspaceID.utf8.elementsEqual(chat.workspaceID.utf8)
                else { continue }
                targets[chat.chatID] = ShownChat(hostID: id, workspaceID: chat.workspaceID, chatID: chat.chatID)
            }
        }
        // A create reply is local to its own Mac until that Mac lists it.
        for key in made.keys where targets[key.chatID]?.hostID != key.hostID {
            targets[key.chatID] = nil
        }
        return targets
    }

    func destination(forChat chatID: String) -> ShownChat? {
        guard let target = chatDestinations()[chatID], target.chatID.utf8.elementsEqual(chatID.utf8) else { return nil }
        return target
    }

    func nextUnread() -> ShownChat? {
        let targets = chatDestinations()
        var current: String?
        let rail = railDots { chat in
            // Keep the exact starting row even if its ID alone is ambiguous.
            if chat == shown {
                current = chat.chatID
                return true
            }
            return targets[chat.chatID] == chat
        }
        guard let next = NextUnread.next(rail: rail, currentChatID: current) else { return nil }
        return targets[next]
    }

    /// The first host listing a workspace. A workspace ID alone cannot route a chat.
    public func hostID(ofWorkspace workspaceID: String) -> String? {
        currentHosts().first { $0.work.workspaces.contains { $0.workspaceID == workspaceID } }?.chip.id
    }

    // MARK: - The shell

    /// The model of the shell with what the chats add: a workspace that
    /// shows a chat has its branch as the subtitle, in place of the long
    /// line of part 2.
    public func decorate(_ model: ShellModel) -> ShellModel {
        var model = model
        if shown != nil, let selection = selection(), !selection.workspace.branch.isEmpty {
            model.subtitle = selection.workspace.branch
        }
        return model
    }

    /// Puts the tabs, the panes and the question into the shell, as the
    /// state says now.
    public func render() {
        installHooks()
        // Part 28: another chat in front, or the pane gone, ends a dictation as ✓ does.
        defer { finishDictationOutOfFront() }
        defer { refreshComposerTools() }
        syncModelCatalog()
        guard let selection = selection() else {
            shell.setHeaderCenter(nil, width: 0)
            placePanes()
            syncFollows()
            renderSheet()
            return
        }
        let chats = chats(ofWorkspace: selection.workspace.workspaceID, onHost: selection.hostID)
        let hasTabs = !chats.isEmpty || selection.workspace.state == .ready
        // The dock draws its own tabs. It still needs the agent menu anchor and a refresh of its marks.
        header.tabs.showsAgentMenu = hasTabs && !agents(onHost: selection.hostID).isEmpty
        if !hasTabs || shell is DockAppHost || shell is DockChatHost {
            shell.setHeaderCenter(nil, width: 0)
        } else {
            // A nested chat sits right after its parent (CONTRACTS-4.md 11.6).
            let tabs = NestedRuns.ordered(chats).map {
                ChatTab(id: $0.chat.chatID, title: $0.chat.title, dot: dot(of: $0.chat, onHost: selection.hostID), depth: $0.depth, orphan: $0.orphan)
            }
            if header.tabs.tabs != tabs { header.tabs.tabs = tabs }
            if header.tabs.selectedID != shown?.chatID { header.tabs.selectedID = shown?.chatID }
            shell.setHeaderCenter(header, width: header.fittingSize.width)
            header.needsLayout = true
        }
        placePanes()
        // Card A966: a pane made now for a followed chat takes its state.
        syncFollows()
        // A chat that just came in front takes the keyboard.
        if wantsKeyboard, shown != nil {
            wantsKeyboard = false
            focusComposer()
        }
        renderSheet()
    }

    /// True while the middle of the window is a chat.
    public var showsChat: Bool { shown != nil }

    /// The list and the composer of the chat in front.
    func renderPane() {
        guard let frontSlot else { return }
        renderPane(frontSlot)
    }

    /// The list and the composer of a chat with a pane.
    func renderPane(_ slot: ChatPaneSlot) {
        // Card A966b: a pane made for a followed chat draws the state it held.
        adopt(slot)
        let shown = slot.chat
        let pane = slot.pane
        // Card A3002: what the host dropped leaves the owner's clicks and edits first, so the box below shows
        // the right draft.
        pruneChief(onHost: shown.hostID)
        var state = state(in: shown)
        let record = record(of: shown) ?? state.chat
        let host = chip(ofHost: shown.hostID)
        // While its history replays (or before its first reset) the list
        // keeps what it shows: no row one by one, and no words of an empty
        // chat for a chat that is not empty. What is beside the list (the
        // button Stop, a limit) is of now, from the host's record. With no
        // turn that runs, a prompt that waits is one of a turn of before.
        let replaying = replays(slot)
        if replaying {
            state.chat.state = record.state
            if ![.starting, .running, .compacting].contains(record.state) { state.queue.removeAll { $0.state != .sending } }
        }

        let list = pane.list
        if slot.sentData?.current(slot, in: self) == false { slot.forgetDataChips() }
        if list.host?.id != host?.id { slot.rowsAreStale = true }
        if list.host != host { list.host = host }
        if list.chatID != shown.chatID { list.chatID = shown.chatID }
        let fileKey = ReviewController.Key(hostID: shown.hostID, workspaceID: shown.workspaceID)
        list.fileListing = fileReview?.chatFiles(for: fileKey)
        let origin = list.fileListing == nil ? nil : fileReview.flatMap { ReviewChatReturn(shown, in: $0) }
        list.onFileReference = { [weak self, weak slot] file in
            guard let self, let slot, self.slots[shown.chatID] === slot, file.workspace == fileKey else { return }
            self.fileReview?.openChatFile(file, from: slot, origin: origin)
        }
        // Card A3002 (10.3 rule 4): in a thread of Chief, a wake is drawn folded to its first event.
        let thread = workHost(shown.hostID)?.work.isChiefThread(shown.chatID) == true
        if list.foldsWakes != thread {
            list.foldsWakes = thread
            slot.rowsAreStale = true
        }
        let transcript = ChatKey(hostID: shown.hostID, chatID: shown.chatID)
        let full = fullChiefTranscripts.contains(transcript)
        if thread {
            let session = MacChiefWork.session(shown.hostID, thread: shown.chatID, app: fileReview?.feedApp) { [weak self, weak slot] in
                guard let self, let slot else { return false }
                return self.frontSlot === slot && self.shown == shown && !self.replays(slot)
            }
            pane.showChiefWork(MacChiefWorkBar(full: full, session: session, chat: { [weak self, weak slot] in
                guard let self, let slot, self.frontSlot === slot, !self.replays(slot),
                      let link = self.connection(shown.hostID), slot.model?.holdsCurrentTranscript(on: link) == true
                else { return nil }
                return self.state(in: shown)
            }, toggle: { [weak self, weak slot] in
                guard let self, let slot, self.slots[shown.chatID] === slot else { return }
                if full { self.fullChiefTranscripts.remove(transcript) } else { self.fullChiefTranscripts.insert(transcript) }
                slot.rowsAreStale = true
                self.renderPane(slot)
            }, open: { [weak pane] entry in
                guard let pane, let dock = pane.window?.windowController as? DockWindowController else { return }
                if entry.link.kind == .item {
                    dock.showNeedsYou(nil)
                    dock.dashboard?.model.pickNeedsYou(NeedsYouKey.chief(shown.hostID, entry.link.itemID))
                } else if !entry.link.planID.isEmpty {
                    ChiefAsk.showPlan(entry.link.planID, from: pane)
                } else if !entry.workspaceID.isEmpty, let model = dock.dashboard?.model {
                    DashboardPlans.of(model).openWorkspace(shown.hostID, entry.workspaceID, entry.chatID)
                }
            }))
        } else {
            pane.showChiefWork(nil)
        }
        // Card A945b: in a workspace that moves or moved, the buttons of the
        // list that would send are off, with the reason.
        let moved = movedReason(of: shown)
        if list.offReason != moved { list.offReason = moved }
        let place = selection().flatMap { item in
            item.hostID == shown.hostID && item.workspace.workspaceID == shown.workspaceID ? item : nil
        }
        let name = place.map { WorkspaceHeader.title($0.workspace) } ?? ""
        if !thread, !name.isEmpty, let host, host.id == shown.hostID, ChatStarter.empty(record, in: shown),
           !host.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           !host.name.unicodeScalars.contains(where: { $0.properties.isBidiControl || $0.properties.generalCategory == .control }) {
            list.emptyMachineName = host.name
        } else {
            list.emptyMachineName = nil
        }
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
        let loading = slot.model != nil && (replaying || state.chat.chatID.isEmpty)
        if !replaying, slot.rowsAreStale || nested != slot.nested {
            slot.rowsAreStale = false
            slot.nested = nested
            let rows = ChatRows.make(state, nestedRuns: nested, timeZone: timeZone, locale: locale, agents: agents(onHost: shown.hostID),
                                     fileReferences: true)
            let artifacts = ChatArtifactReference.groups(rows, state: state, slot: slot, in: self)
            list.onArtifact = { [weak self, weak slot] reference, path in
                guard let self, let slot, !slot.rowsAreStale else { return }
                reference.open(path, from: slot, in: self)
            }
            let visible: [ChatRow]
            if thread && !full {
                let quiet = QuietChief(state)
                visible = rows.filter { row in
                    // Keep the summary disclosure available after the turn ends.
                    if case .reasoning(let thought) = row, !thought.redacted, !thought.text.isEmpty { return true }
                    return !quiet.hides(row)
                }
            } else {
                visible = rows
            }
            list.setRows(visible, hasOlder: state.hasOlder && slot.model != nil, state: state, chat: shown, artifacts: artifacts,
                         dataChips: slot.sentData?.displayed(in: state) ?? [:])
        }
        // After its rows are in: the words of an empty chat do not show in between.
        if list.isCatchingUp != loading { list.isCatchingUp = loading }
        pane.parent = parentLink(of: record, in: shown)
        // The list draws at the next display frame. With no window on the
        // screen (a screenshot, a test) there is no frame.
        pane.applyOffScreen()

        var composer = ComposerModel()
        composer.draft = draft(of: shown.chatID)
        composer.modelID = record.model
        composer.newChatModels = freshModelChoices(inWorkspace: shown.workspaceID, onHost: shown.hostID).filter { $0.agent != record.agent }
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
        if !record.capabilities.isEmpty { composer.capabilities = record.capabilities }
        askAgentModelsEarly(for: record, of: shown)
        composer.modelList = modelList(of: shown, record: record)
        composer.attachments = attachments[shown.attachmentKey] ?? []
        composer.queue = ChatRows.queue(state)
        composer.hostName = host?.name ?? ""
        composer.hostColorHex = host?.colorHex ?? ""
        switch state.sessionState {
        case .starting, .running, .compacting: composer.isRunning = true
        default: composer.isRunning = false
        }
        // Part 17 (CONTRACTS-17.md 2.3 rule 3): a queued prompt says why it
        // waits, from the session and the workspace's setup step.
        composer.sessionState = state.sessionState
        let workspace = workHost(shown.hostID)?.work.workspaces.first { $0.workspaceID == shown.workspaceID }
        if let workspace, workspace.state == .creating { composer.workspaceStep = WorkspaceList.stepText(workspace.step) }
        // Card A935: no chat from the app in a workspace that moves or
        // moved (CONTRACTS-8.md 7.12); the composer says why.
        composer.isEnabled = isReady(shown.hostID) && moved == nil
        if let moved { composer.placeholder = moved }
        // Part 28: the dictation bar while the mic writes into this chat, and why the last one ended early.
        composer.dictation = dictationLook(of: shown.chatID)
        composer.dictationError = mic.errors[shown.chatID]
        if pane.composer.model != composer {
            pane.composer.model = composer
            pane.routeDropsToThePane()
            pane.needsLayout = true
        }
        // Card A945: the reason stays above the composer while the
        // workspace moves or moved, a draft in the box or not.
        pane.notice = moved ?? slot.lastError
        // Card A1704b: the line of a machine that does not answer has its button while it is that line.
        pane.connectAgain = moved == nil ? slot.unanswered.flatMap { $0.text == slot.lastError ? unanswered[$0.hostID] : nil } : nil
        pane.limit = limitModel(of: shown, record: record, state: state, names: names)
        if firstChats.contains(transcript), !ChatStarter.empty(record, in: shown) || !state.entries.isEmpty || !state.queue.isEmpty
            || chats(ofWorkspace: shown.workspaceID, onHost: shown.hostID).count > 1 {
            firstChats.remove(transcript)
        }
        let opening = firstChats.contains(transcript)
        let centered = opening && (loading || list.emptyForStarters) && pane.notice == nil && pane.limit == nil
        if list.isHidden != centered {
            list.isHidden = centered
            pane.needsLayout = true
        }
        // Card A1711: the line of the workspace's stage above the chat. Card A3002: none in Chief's own workspace.
        let work = workHost(shown.hostID)?.work
        pane.progress = opening || work?.isChiefWorkspace(shown.workspaceID) == true ? nil : WorkspaceStages.progress(ofWorkspace: shown.workspaceID, in: work)
        // Card A3002: the strip above the box, the level chip right of the stage, the wakes of a thread folded.
        renderChief(slot, work: work)
        if slot === frontSlot {
            (shell as? DockAppHost)?.controller.dock.showOpeningChat(opening ? DockChatHost.panelID(shown.chatID) : nil)
            pane.refreshPage = { [weak self] in self?.refreshChatPage() }
            refreshChatPage()
        } else {
            pane.setPage(nil)
        }
        updateStarters(slot, record: record, state: state)
    }

    private weak var toolsComposer: ComposerView?
    // A pane can hand its watch to a background follower and get it back.
    // The notice can be dismissed long before the stream gets a new reset.
    private let failedWatches = NSHashTable<ChatModel>(options: [.weakMemory, .objectPointerPersonality])

    func failedToolsWatch(_ model: ChatModel) -> Bool {
        failedWatches.contains(model)
    }

    /// Resolve ownership on a shell change or replay, never for each streamed text fragment.
    private func refreshComposerTools() {
        let slot = frontSlot
        if toolsComposer !== slot?.pane.composer { toolsComposer?.setTools(nil) }
        toolsComposer = slot?.pane.composer
        guard let slot else { return }
        slot.pane.composer.setTools(composerTools(in: slot)) { [weak self, weak slot] target in
            guard let self, let slot else { return }
            self.openTools(target, in: slot)
        }
    }

    struct ComposerTools: Equatable {
        let source: AppModel.ToolSource
        let visit: UUID
        let choice: UUID?
    }

    private func composerTools(in slot: ChatPaneSlot) -> ComposerTools? {
        let chat = slot.chat
        guard frontSlot === slot, shown == chat, let model = slot.model, !failedToolsWatch(model),
              !isBehind(ofChat: chat.chatID, onHost: chat.hostID),
              let app = fileReview?.feedApp, app.chat === self,
              let source = app.selectedToolsSource, source.shown == chat, source.workspaceState == .ready,
              source.projectCreated > 0, source.organizationCreated > 0,
              let place = app.work.selected, place.workspace.archivedMs == 0,
              let project = place.project, !project.chief, project.createdMs == source.projectCreated,
              project.projectID.utf8.elementsEqual(source.projectID.utf8),
              movedReason(of: chat) == nil else { return nil }
        return ComposerTools(source: source, visit: slot.approvalVisit, choice: chatChoices[chat.workspaceID])
    }

    private func openTools(_ drawn: ComposerTools, in slot: ChatPaneSlot) {
        guard !frontIsStale, !rendering, target() == slot.chat, shell.frontChats.contains(slot.chat.chatID),
              composerTools(in: slot) == drawn, let app = fileReview?.feedApp, !app.anySheetOpen(),
              let dock = app.host as? DockAppHost, dock.controller.chat === self, dock.controller.review === fileReview,
              let window = dock.window, slot.pane.window === window, window.attachedSheet == nil,
              !slot.pane.isHiddenOrHasHiddenAncestor, !slot.pane.visibleRect.isEmpty,
              !dock.controller.root.hasSheet, !dock.controller.home.isOn, !dock.controller.chief.isOn,
              !dock.controller.palette.isOpen, NSApp.modalWindow == nil else { return }
        dock.reviewHost.show(.tools)
        // A closed Tools tab may just have joined a group behind a maximized chat.
        if !dock.shownDrawers.contains(.tools) {
            dock.controller.dock.setGroup(holding: DockReviewHost.panelID(.tools), visible: true)
        }
    }

    private func starterChoices(_ slot: ChatPaneSlot, record: BNChat, state: ChatState) -> [ChatStarter] {
        let chat = slot.chat
        guard !slot.pane.list.isHidden, ChatStarter.empty(record, in: chat), ChatStarter.empty(state.chat, in: chat),
            state.lastSeq == 0, !state.hasOlder, state.entries.isEmpty, state.queue.isEmpty, state.approvals.isEmpty,
            state.startSteps == nil, state.retry == nil, state.nestedRuns.isEmpty, slot.nested.isEmpty, !replays(slot),
            slot.pane.composer.acceptsStarter, draft(of: chat.chatID).isEmpty,
            (attachments[chat.attachmentKey] ?? []).isEmpty, chief.edits[chat.chatID] == nil,
            isReady(chat.hostID), movedReason(of: chat) == nil,
            let work = workHost(chat.hostID)?.work, !work.isChiefWorkspace(chat.workspaceID),
            let workspace = work.workspaces.first(where: { $0.workspaceID == chat.workspaceID }), workspace.state == .ready,
            let project = work.projects.first(where: { $0.projectID == workspace.projectID }), !project.chief
        else { return [] }
        return project.kind == .git ? ChatStarter.allCases : [.tests]
    }

    private func updateStarters(_ slot: ChatPaneSlot, record: BNChat, state: ChatState) {
        let choices = starterChoices(slot, record: record, state: state)
        slot.pane.list.setStarters(choices) { [weak self, weak slot] starter in
            guard let self, let slot else { return }
            self.insertStarter(starter, in: slot)
        }
    }

    private func insertStarter(_ starter: ChatStarter, in slot: ChatPaneSlot) {
        // A pane can be reused for another chat while AppKit is tracking a button.
        func current() -> Bool {
            guard frontSlot === slot, target() == slot.chat, shell.frontChats.contains(slot.chat.chatID),
                !hasSheet, !otherSheetIsOpen(), header.renamingID == nil, slot.pane.list.emptyForStarters,
                let record = record(of: slot.chat) else { return false }
            return starterChoices(slot, record: record, state: state(in: slot.chat)).contains(starter)
        }
        guard current(), let text = slot.pane.composerText, let window = text.window,
            window.makeFirstResponder(text), window.firstResponder === text, current() else { return }
        // Native editing routes through draftChanged and keeps the normal cursor and undo behavior.
        text.insertText(starter.prompt, replacementRange: NSRange(location: 0, length: 0))
    }

    /// Card A935. Why a chat takes nothing from the app: its workspace
    /// moves or moved (`WorkspaceMoveRows.isReadOnly`). "Moving to <name>"
    /// or "Moved to <name>", the name found as `WorkspaceMoveRows.detail`
    /// finds it, else "another host". Card A945: on the target of a move
    /// (step `MOVE_IN`), "Moving here from <name>", the source found by
    /// `came_from_host_id` as the move sheet finds it, else "Moving here".
    /// `nil`: the workspace is in neither state.
    func movedReason(of chat: ShownChat) -> String? {
        movedReason(ofWorkspace: chat.workspaceID, onHost: chat.hostID)
    }

    /// The nested runs of a chat that its state does not hold: for each
    /// chat of the workspace whose parent it is and that no `nested_run`
    /// event of `state` named (an event older than the rows read so far), a
    /// run made from the record of that chat at its `created_ms`.
    private func nestedRuns(of chat: ShownChat, state: ChatState) -> [BNAgentEvent] {
        var events: [BNAgentEvent] = []
        var named = Set(state.nestedRuns.compactMap { event -> String? in
            if case .nestedRun(let run)? = event.body { return run.chatID }
            return nil
        })
        for child in chats(ofWorkspace: chat.workspaceID, onHost: chat.hostID)
        where child.parentChatID == chat.chatID && named.insert(child.chatID).inserted {
            var run = BNNestedRun()
            run.chatID = child.chatID
            run.agent = child.agent
            run.model = child.model
            run.title = child.title
            var event = BNAgentEvent()
            event.tsMs = child.createdMs
            event.body = .nestedRun(run)
            events.append(event)
        }
        return events
    }

    /// The head of a nested chat: its parent, with the title when the
    /// parent is a chat of the workspace. `nil` for a chat of the owner.
    private func parentLink(of record: BNChat, in chat: ShownChat) -> ParentLink? {
        let parentID = record.parentChatID
        guard !parentID.isEmpty, parentID != record.chatID else { return nil }
        let parent = chats(ofWorkspace: chat.workspaceID, onHost: chat.hostID).first { $0.chatID == parentID }
        return ParentLink(title: parent?.title, chatID: parentID)
    }

    /// The names of the accounts that a chat can run under. Empty for an
    /// agent that has one account only.
    /// The organization of the chat's workspace, as its host lists it. Nil
    /// when the chat is not the selected workspace's.
    private func organization(of chat: ShownChat) -> BNOrganization? {
        guard let selection = selection(), selection.workspace.workspaceID == chat.workspaceID,
            let work = hosts().first(where: { $0.chip.id == chat.hostID })?.work
        else { return nil }
        return work.organizations.first(where: { $0.organizationID == selection.project?.organizationID })
    }

    private func accountNames(of chat: ShownChat, agent: String) -> [String] {
        // Card A42: a Codex chat changes its account too, among the Codex
        // accounts of its organization, unless its entry names a model
        // provider (CONTRACTS-5.md 3.6, 18.2).
        let entry = agentEntry(agent, onHost: chat.hostID)
        switch entry.kind {
        case .claude: break
        case .codex where entry.modelProvider.provider.isEmpty: break
        default: return []
        }
        let kind = AgentKinds.id(entry.kind)
        guard let selection = selection(), selection.workspace.workspaceID == chat.workspaceID,
            let work = work(ofHost: chat.hostID),
            let organization = work.organizations.first(where: { $0.organizationID == selection.project?.organizationID })
        else { return [] }
        if entry.kind == .claude { return ChatAccounts.names(of: organization.accounts) }
        var names: [String] = []
        for account in organization.accounts where account.agent == kind && !names.contains(account.name) {
            names.append(account.name)
        }
        return names.isEmpty ? ["a"] : names
    }

    /// The line of a chat that waits at a limit, or `nil`: the chat does
    /// not wait, or the owner chose "Wait" for this reset.
    private func limitModel(of chat: ShownChat, record: BNChat, state: ChatState, names: [String]) -> LimitWaitModel? {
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
        // To-do 23: only the host's list follows `continues_at_ms` (the engine publishes the chat when it
        // arms or drops the continue); the stream's copy is the one of its start.
        let defaultChoice = organization(of: chat)?.continueAtReset ?? ""
        model.restart = restartTarget(chat, record: record, state: state, defaultChoice: defaultChoice)
        model.restartEnabled = model.restart != nil && !record.hasResetTooFar
        if record.hasResetTooFar {
            if model.restart != nil && UsageWait.resetTooFar(record) {
                model.text += " " + UsageWait.resetTooFarReason + "."
            }
        } else {
            model.goesOn = ChatAccounts.goesOn(chat: record.continueAtReset, organization: defaultChoice)
            model.goOnText = ChatAccounts.goOnText(
                continuesAtMs: record.continuesAtMs, resetsAtMs: resets, now: now(), timeZone: timeZone, locale: locale)
        }
        // Every account but the limited one: also the one the chat is on
        // now, when it was moved and its turn did not start ("try again").
        let all = names.contains(record.account) ? names : [record.account] + names
        model.otherAccounts = ChatAccounts.others(all, current: limited)
        model.isEnabled = isReady(chat.hostID) && !limitBusy.contains(chat.chatID)
        model.continueOffReason = movedReason(of: chat) ?? ""
        return model
    }

    private func restartTarget(
        _ chat: ShownChat, record: BNChat, state: ChatState, defaultChoice: String
    ) -> LimitWaitModel.Restart? {
        let id = chat.hostID
        guard record.state == .limitWait, record.lastSeq > 0, record.parentChatID.isEmpty,
              record.pendingApprovals == 0, !record.hasRetry, state.approvals.isEmpty,
              let slot = slots[chat.chatID], slot.chat == chat, isReady(id), hasHostSnapshot(id),
              !isBehind(ofChat: chat.chatID, onHost: id), let link = connection(id),
              let selected = selection(), selected.hostID == id, selected.workspace.workspaceID == chat.workspaceID,
              selected.workspace.state == .ready, selected.project?.chief == false, movedReason(of: chat) == nil,
              workHost(id)?.work.chats.filter({ $0.chatID == chat.chatID }) == [record] else { return nil }
        if !state.chat.chatID.isEmpty {
            guard state.sessionState == .limitWait, state.chat.chatID == record.chatID,
                  state.chat.workspaceID == record.workspaceID, state.chat.createdMs == record.createdMs else { return nil }
        }
        let app = fileReview?.feedApp
        let welcome = app?.dashboardGeneration(id)
        if let app {
            guard welcome != nil, LiveMachineTarget.resolve(id, in: app)?.connection === link else { return nil }
        }
        return .init(chat: record, visit: slot.approvalVisit, link: ObjectIdentifier(link),
                     welcome: welcome, organizationDefault: defaultChoice)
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

    /// Gives the keyboard to the text of the composer of the chat in front.
    public func focusComposer() {
        guard !hasSheet, !otherSheetIsOpen(), let text = frontSlot?.pane.composerText, text.window != nil else { return }
        text.window?.makeFirstResponder(text)
    }

    /// True when the keyboard is in the chat in front: in its list or its composer.
    public var hasKeyboard: Bool {
        paneHasKeyboard(shown)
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
        // Card A924. A press of the mouse, or the keyboard, in the pane of
        // another chat on the screen makes that chat the chat in front.
        if mouseMonitor == nil {
            mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
                guard let self, event.window === self.shell.window else { return event }
                self.mousePressed(at: event.locationInWindow)
                return event
            }
        }
        if keyboardObservation == nil, let window = shell.window {
            keyboardObservation = window.observe(\.firstResponder, options: [.new]) { [weak self] window, _ in
                MainActor.assumeIsolated { self?.keyboardMoved(to: window.firstResponder) }
            }
        }
    }

    // MARK: - What the connection tells

    /// An event of `chatEvents` of a host, for the chat with a pane that it names.
    public func receive(_ event: ChatEvent, from hostID: String) {
        let chatID: String
        switch event {
        case .streamFailed(let id, _, let message):
            if let slot = slots[id], slot.chat.hostID == hostID {
                if let model = slot.model { failedWatches.add(model) }
                slot.pane.composer.setTools(nil)
                slot.forgetDataChips()
                fail("The stream of this chat stopped", message, in: slot.chat)
                changed()
            } else {
                receiveFollowed(event, from: hostID)
            }
            return
        case .catchingUp(let id, let behind):
            // The Mac shows no "catching up" mark for a chat. Card A966b:
            // answers from outside its card wait for it, and a followed
            // chat draws once at the end of a replay.
            if behind, let slot = slots[id], slot.chat.hostID == hostID { slot.forgetDataChips() }
            noteCatchingUp(id, behind, from: hostID)
            if behind, shown?.chatID == id, shown?.hostID == hostID { toolsComposer?.setTools(nil) }
            return
        case .reset(let id, _), .event(let id, _):
            chatID = id
        }
        if !follows.chats.isEmpty { adoptFollowed() }
        var recovered = false
        if case .reset(_, let reset) = event, reset.chat.chatID.utf8.elementsEqual(chatID.utf8),
           let record = workHost(hostID)?.work.chats.first(where: { $0.chatID == chatID }),
           record.workspaceID.utf8.elementsEqual(reset.chat.workspaceID.utf8), record.createdMs == reset.chat.createdMs {
            let slot = slots[chatID]
            let watch = slot?.chat.hostID == hostID ? slot?.model : follows.chats[ChatKey(hostID: hostID, chatID: chatID)]?.model
            if let watch, failedToolsWatch(watch) {
                failedWatches.remove(watch)
                recovered = true
            }
        }
        guard let slot = slots[chatID], slot.chat.hostID == hostID, let model = slot.model else {
            receiveFollowed(event, from: hostID)
            return
        }
        let dotChanged = inOnePass { () -> Bool in
            let before = replays(slot) ? nil : shellKey(slot)
            if case .reset = event {
                slot.forgetDataChips()
                slot.approvalVisit = UUID()
            }
            model.receive(event)
            if case .event(_, let event) = event, event.seq > 0, case .prompt(let prompt)? = event.body {
                endSend(prompt.promptID)
                if prompt.state == .cancelled { slot.sentData?.cancel(prompt.promptID) }
            }
            noteEdits(event, of: slot)
            slot.rowsAreStale = true
            // An event of the history draws nothing: its end draws all of it at once.
            if case .event = event, replays(slot) {
                drawIfStalled(slot)
                return false
            }
            return before.map { paneChanged(slot, from: $0) } ?? true
        }
        if dotChanged || recovered { changed() }
        else if case .reset = event, slot === frontSlot { refreshComposerTools() }
    }

    /// The history of a chat with a pane still replays: its stream is
    /// behind, and the events have not reached the number of its reset.
    /// Its rows are not made until then (`renderPane`): the history lands
    /// in one draw, not event by event.
    func replays(_ slot: ChatPaneSlot) -> Bool {
        slot.model != nil && replays(ofChat: slot.chat.chatID, onHost: slot.chat.hostID)
    }

    /// The same for any chat that this app holds, in front or followed: its
    /// state walks through the turns of before, so nothing shows it as the
    /// state of now.
    func replays(ofChat chatID: String, onHost hostID: String) -> Bool {
        guard follows.behind.contains(ChatKey(hostID: hostID, chatID: chatID)), let state = heldState(ofChat: chatID, onHost: hostID) else { return false }
        return state.lastSeq < state.chat.lastSeq
    }

    /// A history that stops on its way (a slow link, or one that is cut):
    /// what is beside the list (the queue, the buttons) is drawn without
    /// its end. The list keeps what it shows.
    private func drawIfStalled(_ slot: ChatPaneSlot) {
        slot.stall?.cancel()
        slot.stall = Task { [weak self, weak slot] in
            try? await Task.sleep(for: Self.stalledAfter)
            guard !Task.isCancelled, let self, let slot, slots[slot.chat.chatID] === slot, replays(slot) else { return }
            renderPane(slot)
        }
    }

    /// The stream of a chat with a pane is current again: all of it, in one draw.
    func caughtUp(_ key: ChatKey) {
        guard let slot = slots[key.chatID], slot.chat.hostID == key.hostID, slot.model != nil else { return }
        if slot.editedInHistory {
            slot.editedInHistory = false
            turnEdited(key.hostID, slot.chat.workspaceID)
        }
        if windowIsKey() { markSeen(slot.chat) }
        changed()
    }

    /// CONTRACTS-6.md 3.5: the files and the diff are read again at the
    /// end of a turn that had a tool call of the kind `EDIT`, not at each call.
    private func noteEdits(_ event: ChatEvent, of slot: ChatPaneSlot) {
        let chat = slot.chat
        guard case .event(let chatID, let event) = event, chatID == chat.chatID else { return }
        switch event.body {
        case .itemStarted(let started)? where started.item.toolKind == .edit: slot.editTurns.insert(event.turnID)
        case .itemUpdated(let updated)? where updated.item.toolKind == .edit: slot.editTurns.insert(event.turnID)
        case .itemCompleted(let completed)? where completed.item.toolKind == .edit: slot.editTurns.insert(event.turnID)
        case .turnCompleted?:
            guard slot.editTurns.remove(event.turnID) != nil else { return }
            // The turns of a history that replays ask for one read at its end, not for one each.
            slot.editedInHistory = replays(slot)
            if !slot.editedInHistory { turnEdited(chat.hostID, chat.workspaceID) }
        default: break
        }
    }

    /// A message of the `host` stream of a host: the record of a chat with
    /// a pane may be in it.
    public func receive(_ message: BNHostMessage, from hostID: String) {
        forgetKeys(message, from: hostID)
        // An entry added, edited or removed: its list is asked again.
        if let agent = part5.agentLists.apply(message, host: hostID) {
            part5.listsAsked.remove("\(hostID)/\(agent)")
            invalidateProjectModels(hostID)
        } else if case .hostEvent(let event)? = message.body, case .organizationUpserted? = event.event {
            invalidateProjectModels(hostID)
        }
        for slot in slots.values where slot.chat.hostID == hostID {
            guard let model = slot.model else { continue }
            let before = model.state
            model.receive(message)
            if model.state != before { slot.rowsAreStale = true }
        }
        receiveFollowed(message, from: hostID)
    }

    /// Fix wave "mac", item 3. What the defaults keep of a chat goes with
    /// it: its seen position and its draft when the host removes it; the
    /// chat selected in a workspace, and the seen positions and drafts of its
    /// chats, when the host removes the workspace. Archived, a workspace
    /// loses only its selected chat: "Restore" brings its chats back, and
    /// they must not all show as unread, nor lose a draft.
    ///
    /// Removing an old copy clears that host's position. A draft and selection
    /// still belong to the shared ID until the last copy is gone.
    private func forgetKeys(_ message: BNHostMessage, from hostID: String) {
        if case .resumeReset(let reset)? = message.body, case .host(let host)? = reset.state {
            made = made.filter { $0.key.hostID != hostID }
            if host.hasSnapshot, !attachments.isEmpty || !sendingFiles.isEmpty {
                let listed = Set(host.snapshot.chats.map(\.chatID))
                let pending = Set(attachments.keys).union(sendingFiles.keys)
                for key in pending where key.hostID == hostID && !listed.contains(key.chatID) {
                    forgetAttachments(key)
                }
            }
        }
        guard case .hostEvent(let hostEvent)? = message.body else { return }
        // The hosts now, not the copy of a pass: the event is applied.
        let others = hosts().filter { $0.chip.id != hostID }
        func elsewhere(chat id: String) -> Bool { others.contains { $0.work.chats.contains { $0.chatID == id } } }
        switch hostEvent.event {
        case .chatRemoved(let removed)?:
            forgetChat(removed.id, onHost: hostID, elsewhere: elsewhere(chat: removed.id))
        case .workspaceRemoved(let removed)?:
            if !others.contains(where: { $0.work.workspaces.contains { $0.workspaceID == removed.id } }) { forgetSelected(ofWorkspace: removed.id) }
            // The host keeps the chats of a removed workspace in its list until it removes each.
            for chat in chats(ofWorkspace: removed.id, onHost: hostID) {
                forgetChat(chat.chatID, onHost: hostID, elsewhere: elsewhere(chat: chat.chatID))
            }
        case .workspaceUpserted(let workspace)? where workspace.state == .archived:
            forgetSelected(ofWorkspace: workspace.workspaceID)
        default:
            break
        }
    }

    private func forgetChat(_ chatID: String, onHost hostID: String, elsewhere: Bool) {
        let key = ChatKey(hostID: hostID, chatID: chatID)
        forgetAttachments(key)
        made[key] = nil
        seen[key] = nil
        unsavedSeen.remove(key)
        seenWritten[key] = nil
        let scoped = Self.seenHostsKey(chatID)
        var positions = defaults?.dictionary(forKey: scoped) ?? [:]
        let removed = positions.removeValue(forKey: hostID)
        if !positions.isEmpty || (elsewhere && (defaults?.integer(forKey: Self.seenKey(chatID)) ?? 0) > 0) {
            defaults?.set(positions, forKey: scoped)
        } else {
            defaults?.removeObject(forKey: scoped)
        }
        if elsewhere {
            if listingsKnown, let remaining = soleOwner(of: chatID, excluding: hostID), let value = positions[remaining] as? Int {
                defaults?.set(value, forKey: Self.seenKey(chatID))
            } else if removed != nil {
                defaults?.removeObject(forKey: Self.seenKey(chatID))
            }
            return
        }
        drafts[chatID] = nil
        unsavedDrafts.remove(chatID)
        defaults?.removeObject(forKey: Self.seenKey(chatID))
        defaults?.removeObject(forKey: Self.draftKey(chatID))
    }

    private func forgetSelected(ofWorkspace workspaceID: String) {
        selected[workspaceID] = nil
        chatChoices[workspaceID] = nil
        defaults?.removeObject(forKey: Self.selectedKey(workspaceID))
    }

    /// What the shell model shows of a chat with a pane: its dot, and
    /// whether it retries (card A1901: the line at the top of the window
    /// and the mark of its workspace).
    private struct ShellKey: Equatable {
        var dot: AgentDot
        var retrying: Bool
    }

    private func shellKey(_ slot: ChatPaneSlot) -> ShellKey {
        let record = self.record(of: slot.chat)
        return ShellKey(
            dot: record.map { dot(of: $0, onHost: slot.chat.hostID) } ?? .idle, retrying: record.map { isRetrying($0, onHost: slot.chat.hostID) } ?? false)
    }

    /// The state of a chat with a pane changed. Its pane is drawn again.
    /// The whole shell only when what it shows of the chat changed: a text
    /// that streams changes many times each second.
    private func stateChanged(_ slot: ChatPaneSlot, from before: ShellKey) {
        if inOnePass({ paneChanged(slot, from: before) }) { changed() }
    }

    /// Draws the pane of a chat whose state changed. True when what the
    /// shell shows of it changed: then the owner draws the whole shell,
    /// the pane with it.
    private func paneChanged(_ slot: ChatPaneSlot, from before: ShellKey) -> Bool {
        slot.rowsAreStale = true
        if windowIsKey() { markSeen(slot.chat) }
        guard shellKey(slot) == before else { return true }
        renderPane(slot)
        return false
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

    func select(_ chatID: String, inWorkspace workspaceID: String) {
        selected[workspaceID] = chatID
        chatChoices[workspaceID] = UUID()
        defaults?.set(chatID, forKey: Self.selectedKey(workspaceID))
    }

    /// A chat picked outside its tabs (the Sidebar, the panel of a workspace): its workspace shows it, at once when it
    /// is the one in front.
    func pick(_ chatID: String, inWorkspace workspaceID: String) {
        select(chatID, inWorkspace: workspaceID)
        changed()
    }

    /// The chat that the selected workspace shows.
    var shownChatID: String? { target()?.chatID }

    private func newChatRequest(_ workspaceID: String, on hostID: String, agent: String?, model: String?,
                                project: ProjectChatDefaults.Choice?) -> BNCreateChat {
        let agentID = agentForNewChat(inWorkspace: workspaceID, onHost: hostID, chosen: agent ?? project?.agent ?? chatSettings.newChatAgent)
        let saved = newChatChoices(agent: agentID, onHost: hostID)
        return .with {
            $0.workspaceID = workspaceID
            $0.agent = agentID
            $0.model = model ?? project?.model ?? saved.model
            $0.effort = model == nil ? (project?.effort ?? saved.effort) : ""
        }
    }

    /// New workspaces whose first chat is on its way: the overview offers no second one meanwhile.
    private(set) var openingFirstChat: Set<String> = []

    func openFirstChat(in space: WorkSelection, on link: Connection, generation: Int) {
        let host = space.hostID
        let id = space.workspace.workspaceID
        let project = projectChatChoice(id, on: host)
        let request = newChatRequest(id, on: host, agent: nil, model: nil, project: project)
        let current = { [weak self] in
            guard let self, self.connection(host) === link, self.isReady(host), self.hasHostSnapshot(host),
                  self.selection() == space else { return false }
            return self.chats(ofWorkspace: id, onHost: host).isEmpty
        }
        let create = enqueue(on: link, ofHost: host, checking: { [weak self] in
            current() && self?.projectChatChoice(id, on: host) == project
        }) {
            try await $0.runWorkspaceStart(.createChat(request), generation: generation)
        }
        openingFirstChat.insert(id)
        Task {
            defer { openingFirstChat.remove(id) }
            do {
                let result = try await create.value
                if case .error(let error) = result.result { throw CommandError(code: error.code, message: error.message) }
                // A stream event may already have opened the chat. Never raise it
                // again over a tab the owner has since selected.
                guard await link.chatActionGeneration == generation, connection(host) === link, selection() == space else { return }
                guard case .chat(let chat) = result.result, chat.workspaceID == id, BastionID.isValid(chat.chatID),
                      chat.parentChatID.isEmpty, AgentKinds.orClaude(chat.agent) == AgentKinds.orClaude(request.agent) else {
                    notice("The first chat was not confirmed. Check the workspace before opening another chat.")
                    return
                }
                let opened = ShownChat(hostID: host, workspaceID: id, chatID: chat.chatID)
                let key = ChatKey(hostID: host, chatID: chat.chatID)
                if shown == opened {
                    firstChats.insert(key)
                    renderPane()
                    return
                }
                guard current(), !currentHosts().contains(where: { $0.work.chats.contains { $0.chatID == chat.chatID } }) else { return }
                firstChats.insert(key)
                made[key] = chat
                changed()
            } catch is Unsent {
                notice("The workspace or chat settings changed before the first chat could open.")
            } catch {
                notice("Could not confirm the first chat: \(Self.text(of: error))")
            }
        }
    }

    /// "+": a new chat with the defaults of the host, selected. Returns its
    /// ID, or `nil` when the host refused: the notice says why. `agent`
    /// (card A42): an explicit choice; otherwise the saved default, then the
    /// workspace's last agent (CONTRACTS-5.md 18.1). An explicit model starts
    /// with that model's default effort.
    @discardableResult
    public func newChat(inWorkspace workspaceID: String, onHost hostID: String, agent: String? = nil, model selectedModel: String? = nil) async -> String? {
        // Card A945: no chat is made in a workspace that moves or moved
        // (CONTRACTS-8.md 7.12). Its "+" offers none; this only logs, so no
        // stale line is left above a composer for when it is ready again.
        if let moved = movedReason(ofWorkspace: workspaceID, onHost: hostID) {
            notice("No chat was made: \(moved)")
            return nil
        }
        guard let connection = connection(hostID) else {
            fail("No chat was made", "no connection to this host")
            return nil
        }
        let project = agent == nil && selectedModel == nil ? projectChatChoice(workspaceID, on: hostID) : nil
        let request = newChatRequest(workspaceID, on: hostID, agent: agent, model: selectedModel, project: project)
        let create = enqueue(on: connection, ofHost: hostID, checking: { [weak self] in
            project == nil || self?.projectChatChoice(workspaceID, on: hostID) == project
        }) {
            try await $0.createChat(workspaceID: workspaceID, model: request.model, effort: request.effort, agent: request.agent)
        }
        do {
            let chat = try await create.value
            // The agent of the menu is the one that "+" takes from now on.
            if agent != nil, !request.agent.isEmpty { rememberAgent(request.agent, inWorkspace: workspaceID) }
            made[ChatKey(hostID: hostID, chatID: chat.chatID)] = chat
            select(chat.chatID, inWorkspace: workspaceID)
            changed()
            focusComposer()
            return chat.chatID
        } catch {
            fail("No chat was made", error)
            return nil
        }
    }

    /// Card A951. The model and the effort of the Chat page for a new chat
    /// of `agentID` on `hostID`. The model is of one agent: another agent
    /// starts with its default. Each is checked against the lists this host
    /// gave for that agent (its chats' lists, then the entry's own); with no
    /// list yet the saved model is sent as it is, since it came from a host's
    /// list (an app with no list of its own never drops it). A model that a
    /// list lacks is not sent: the agent starts with its default.
    /// Card A951b: a list's efforts are of the model its chat had when it was
    /// asked (CONTRACTS-5.md 11), so the effort is taken only from a list of
    /// the model the new chat starts with ("" for the default): an effort of
    /// another model could fail the first prompt (7.2). Claude Code's efforts
    /// are the same for each model: any of its lists holds them.
    func newChatChoices(agent agentID: String, onHost hostID: String) -> (model: String, effort: String) {
        let entry = agentEntry(agentID, onHost: hostID)
        let model = chatSettings.newChatAgent == entry.agentID ? chatSettings.newChatModel : ""
        let effort = chatSettings.newChatEffort
        guard !model.isEmpty || !effort.isEmpty else { return ("", "") }
        let chatLists = knownModelLists(of: entry.agentID, onHost: hostID)
        let lists = chatLists.map(\.list) + [part5.agentLists.list(host: hostID, agent: entry.agentID)].compactMap { $0 }
        let isClaude = entry.kind == .claude
        guard let any = lists.first else { return (model, isClaude ? effort : "") }
        let start = lists.contains { $0.models.contains { $0.id == model } } ? model : ""
        let efforts = isClaude ? any.efforts : (chatLists.first { $0.model == start }?.list.efforts ?? [])
        return (start, efforts.contains(effort) ? effort : "")
    }

    /// The lists of models that a host gave for the chats of an agent, as the
    /// composer's model menu shows them, each with the model its chat had
    /// when it was asked. Empty: none came yet.
    private func knownModelLists(of agentID: String, onHost hostID: String) -> [(list: BNModelList, model: String)] {
        let chats = work(ofHost: hostID)?.chats ?? []
        return chats.filter { $0.agent == agentID }.compactMap { chat in
            guard let known = part5.modelLists[chat.chatID], case .loaded(let list) = known.state else { return nil }
            return (list, known.model)
        }
    }

    /// The new title of a chat, from the field of design 15's header or of
    /// a tab of the dock (card A919).
    func rename(_ chatID: String, to title: String) {
        guard let hostID = selection()?.hostID else { return }
        command("The chat was not renamed", onHost: hostID) { _ = try await $0.updateChat(chatID, title: title) }
    }

    // MARK: - The list

    /// An action of the list of the chat in front.
    func send(_ action: ChatListAction) {
        guard let frontSlot else { return }
        send(action, in: frontSlot)
    }

    /// An action of the list of a chat with a pane: it acts on that chat.
    /// One that the owner made (all but `.loadOlder`, which the list sends
    /// by itself) makes that chat the chat in front first.
    func send(_ action: ChatListAction, in slot: ChatPaneSlot) {
        let shown = slot.chat
        if case .loadOlder = action {} else { bringInFront(slot) }
        switch action {
        case .loadOlder:
            guard let model = slot.model else { return }
            Task {
                do {
                    try await model.loadOlder()
                    guard let slot = self.slots[shown.chatID], slot.model === model else { return }
                    slot.rowsAreStale = true
                    self.renderPane(slot)
                } catch {
                    self.fail("The older messages were not read", error, in: shown)
                }
            }
        case .openLink(let url):
            // The list sends only these three. A link never opens anything else.
            guard let scheme = url.scheme?.lowercased(), ["http", "https", "mailto"].contains(scheme) else { return }
            openLink(url)
        case .toggle(let key):
            if slot.pane.list.toggleLiveReasoning(key) { return }
            var open = expanded[shown.chatID] ?? []
            if open.contains(key) { open.remove(key) } else { open.insert(key) }
            expanded[shown.chatID] = open
            renderPane(slot)
        case .restore(let n):
            // Card A945b: no restore in a workspace that moves or moved (CONTRACTS-8.md 7.12).
            guard movedReason(of: shown) == nil else { return }
            restoring = (shown, n)
            renderSheet()
        case .answer(let requestID, let allow):
            guard movedReason(of: shown) == nil else { return }
            answer(requestID, decision: allow ? .allowOnce : .deny, in: shown)
        case .choose(let requestID, let answer):
            guard movedReason(of: shown) == nil else { return }
            self.answer(requestID, with: answer, in: shown)
        case .notice(let rowID, let action):
            run(action, rowID: rowID, in: shown)
        case .decide(let requestID, let option):
            // Card A945: an approval of a workspace that moves or moved is
            // not answered (CONTRACTS-8.md 7.12); the reason is above the composer.
            guard movedReason(of: shown) == nil else { return }
            answer(requestID, decision: option, in: shown)
        case .openChat(let chatID):
            open(chatID, from: shown)
        case .startSteps(let open):
            // Card A1201: the app's setting; every list follows it (`ChatSettings.didChange`).
            chatSettings.setOpensStartSteps(open)
        case .mcpServers:
            if let openServers {
                openServers(shown.hostID)
            } else {
                openAgentsSheet(onHost: shown.hostID)
            }
        case .fullLog(let hostID, let chatID, let start):
            // Card A1205: only for the host and the chat the list was drawn for.
            guard hostID == shown.hostID, chatID == shown.chatID else { return }
            openFullLog(of: shown, start: start, in: slot)
        }
    }

    // MARK: - "Full log" (card A1205)

    /// "Full log" of the steps of a start (CONTRACTS-12.md 10.5 point 3):
    /// `list_log_files` to the host of the chat, then the chat's
    /// `claude_debug` entry (one for each chat, named after its newest file)
    /// opened as the page "Files and logs" opens it: in the app's read-only
    /// window, redacted, on This Mac too. No entry, or an error of
    /// the host: "No log for this start" beside the link, never a dialog.
    /// Bound to the pane it was clicked in (A948b): an answer that comes once
    /// that pane is given up is dropped.
    func openFullLog(of chat: ShownChat, start: String, in slot: ChatPaneSlot) {
        guard let source = logFiles else {
            fullLogLogger.error("Full log: the app gave the chat no way to reach its host")
            showNoLog(true, start: start, in: slot)
            return
        }
        source.send(chat.hostID, .listLogFiles(BNListLogFiles())) { [weak self, weak slot] answer in
            guard let self, let slot, self.slots[chat.chatID] === slot, slot.chat == chat else { return }
            var file: BNLogFile?
            switch answer {
            case .success(.logFiles(let list)):
                file = list.files.first { $0.kind == "claude_debug" && $0.chatID == chat.chatID }
            case .success:
                fullLogLogger.error("list_log_files on \(chat.hostID, privacy: .private): \(DashboardCommandFailure.unexpected.text, privacy: .public)")
            case .failure(let failure):
                // The host's reason can hold a path: private.
                fullLogLogger.error("list_log_files failed on \(chat.hostID, privacy: .private): \(failure.text, privacy: .private)")
            }
            guard let file else { return self.showNoLog(true, start: start, in: slot) }
            guard let host = source.hosts().first(where: { $0.id == chat.hostID }) else {
                fullLogLogger.error("Full log: the host \(chat.hostID, privacy: .private) is not among the app's machines")
                return self.showNoLog(true, start: start, in: slot)
            }
            self.showNoLog(false, start: start, in: slot)
            let entry = FilesPageFacts.entry(
                of: file, kind: FilesKind(raw: file.kind), hostID: chat.hostID, isLocal: host.isLocal, titles: source.chatTitles(chat.hostID),
                nowMs: UInt64(max(0, Date().timeIntervalSince1970 * 1000)))
            self.logActions.open(entry, on: host, send: source.send, tokens: Theme.style)
        }
    }

    /// "No log for this start" beside "Full log" of the start `start`, or not.
    private func showNoLog(_ shows: Bool, start: String, in slot: ChatPaneSlot) {
        let key = StartStepsView.noLogKey(start)
        var open = expanded[slot.chat.chatID] ?? []
        guard open.contains(key) != shows else { return }
        if shows { open.insert(key) } else { open.remove(key) }
        expanded[slot.chat.chatID] = open
        renderPane(slot)
    }

    /// "Allow" or "Deny" of an approval of the chat in front.
    public func answer(_ requestID: String, allow: Bool) {
        answer(requestID, decision: allow ? .allowOnce : .deny)
    }

    /// An option of an approval of the chat in front: "Allow once",
    /// "Always" or "Deny" of an engine question (CONTRACTS-4.md 9 rule 3).
    public func answer(_ requestID: String, decision: BNApprovalOption) {
        guard let shown else { return }
        answer(requestID, decision: decision, in: shown)
    }

    /// An option of an approval of a chat on the screen (card A924: a click
    /// on its card answers that chat, in front or not).
    func answer(_ requestID: String, decision: BNApprovalOption, in chat: ShownChat) {
        command("The answer was not sent", onHost: chat.hostID, in: chat) {
            try await $0.answerApproval(requestID, in: chat.chatID, decision: decision)
        }
    }

    /// Shows another chat of the workspace: the nested chat of a
    /// `nested_run` row, or the parent of a nested chat, from the pane of
    /// `chat`. Card A924: its tab comes in front where it is, else beside
    /// the tab of `chat`.
    func open(_ chatID: String, from chat: ShownChat) {
        select(chatID, inWorkspace: chat.workspaceID)
        bringNear = chat.chatID
        changed()
        focusComposer()
    }

    /// A key of the window. While the first approval of the chat in front
    /// waits and its composer has no text, Return allows it and Escape
    /// denies it. True: the key was used. Only while the keyboard is in
    /// that chat or nowhere: a key that the owner types into a terminal or
    /// a sheet answers nothing.
    public func handleKey(_ event: NSEvent) -> Bool {
        let isReturn = event.keyCode == 36 || event.keyCode == 76
        guard isReturn || event.keyCode == 53 else { return false }
        guard event.modifierFlags.intersection([.shift, .option, .control, .command]).isEmpty else { return false }
        guard let front = frontSlot, !hasSheet, !otherSheetIsOpen(), header.renamingID == nil else { return false }
        // Card A3002: the keys of an open level menu are the menu's, never an answer to a card.
        guard front.pane.levelMenu == nil else { return false }
        // Part 28: while the chat in front dictates, Escape is ✕ and no key
        // answers an approval (Return is ✓ in its composer).
        if dictationLook(of: front.chat.chatID) != nil { return dictationKey(event, in: front) }
        guard movedReason(of: front.chat) == nil else { return false }
        guard let approval = state.approvals.first else { return false }
        let text = front.pane.composerText
        guard text?.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true, text?.hasMarkedText() != true else { return false }
        guard (attachments[front.chat.attachmentKey] ?? []).isEmpty else { return false }
        let responder = front.pane.window?.firstResponder
        guard responder == nil || responder === front.pane.window || hasKeyboard else { return false }
        // Card A42: a card answers with its own buttons. Return takes the
        // first that allows, Escape the first that denies; a card with no
        // usable choice has no answer for Return. Card A973: only a button
        // that is on (none that allows when the host cut the input): a key
        // does no more than a click on the card, and no key gives a lasting
        // yes. Card A975: so Return takes a yes for this once alone, never an
        // agent's "Always allow" (`ALLOW_SESSION`, which Gemini CLI and
        // claude-code-acp list first) nor an engine question's "Always".
        let offered = Self.offeredAnswers(approval.request)
        guard let pick = offered.first(where: { $0.isOn && (isReturn ? Self.isOnce($0.answer) : !$0.allows) }) else { return false }
        answer(approval.id, with: pick.answer, in: front.chat)
        return true
    }

    /// Card A975. An answer that allows this once and no more: Return's only answer.
    static func isOnce(_ answer: ApprovalAnswer) -> Bool {
        switch answer {
        case .decision(let option): option == .allowOnce
        case .choice(_, let kind): kind == .allowOnce
        }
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

    func draft(of chatID: String) -> String {
        if let known = drafts[chatID] { return known }
        let stored = defaults?.string(forKey: Self.draftKey(chatID)) ?? ""
        drafts[chatID] = stored
        return stored
    }

    /// Writes the drafts that changed. While the owner types, at most one
    /// time each second. The app calls it when it stops: the last words
    /// typed must not wait for a timer that never fires (review finding 19).
    /// Card A3002: a box that holds a draft of Chief being edited keeps
    /// what the owner had typed before it, never Chief's text.
    func saveDrafts() {
        draftSaver?.cancel()
        draftSaver = nil
        for chatID in unsavedDrafts {
            let text = chief.edits[chatID]?.before ?? drafts[chatID] ?? ""
            if text.isEmpty {
                defaults?.removeObject(forKey: Self.draftKey(chatID))
            } else {
                defaults?.set(text, forKey: Self.draftKey(chatID))
            }
        }
        unsavedDrafts = []
    }

    func setDraft(_ text: String, of chatID: String) {
        drafts[chatID] = text
        unsavedDrafts.insert(chatID)
        guard draftSaver == nil else { return }
        draftSaver = Task { [weak self] in
            try? await Task.sleep(for: Self.saveInterval)
            guard !Task.isCancelled else { return }
            self?.saveDrafts()
        }
    }

    /// An action of the composer of the chat in front.
    func send(_ action: ComposerAction) {
        guard let frontSlot else { return }
        send(action, in: frontSlot)
    }

    /// An action of the composer of a chat with a pane: it acts on that
    /// chat, and makes it the chat in front (a draft that changes has the
    /// keyboard there already).
    func send(_ action: ComposerAction, in slot: ChatPaneSlot) {
        guard slots[slot.chat.chatID] === slot else { return }
        let shown = slot.chat
        let chatID = shown.chatID
        if case .draftChanged = action {} else { bringInFront(slot) }
        switch action {
        case .draftChanged(let text):
            setDraft(text, of: chatID)
            // The box grows with its text.
            var composer = slot.pane.composer.model
            composer.draft = text
            // Part 28: an edit ends the line of a dictation that ended early.
            mic.errors[chatID] = nil
            composer.dictationError = nil
            slot.pane.composer.model = composer
            slot.pane.needsLayout = true
            if text.isEmpty, let record = record(of: shown) {
                updateStarters(slot, record: record, state: state(in: shown))
            } else {
                slot.pane.list.setStarters([]) { _ in }
            }
        case .send(let text):
            // Part 28: Send while the mic listens is ✓.
            if dictates(shown) { return finishDictation(of: shown) }
            // Card A3002 (10.3 rule 2): the box holds a draft of Chief being edited: it goes as that draft, with this text.
            // It goes once the box cleared itself, which it does right after this action.
            if let edit = chief.edits[chatID] {
                Task { @MainActor in self.sendEdit(edit, text: text, fromBox: true) }
            } else {
                sendPrompt(text, to: shown)
            }
        case .steer(let text):
            sendPrompt(text, to: shown, steer: true)
        case .stop:
            command("The turn was not stopped", onHost: shown.hostID, in: shown) { try await $0.interruptChat(chatID, cancelQueued: false) }
        case .pickModel(let id):
            pick(model: id, in: shown)
        case .newChatModel(let choice):
            Task { await self.newChat(inWorkspace: shown.workspaceID, onHost: shown.hostID, agent: choice.agent, model: choice.model) }
        case .newChatMenuOpened:
            askFreshModels(inWorkspace: shown.workspaceID, onHost: shown.hostID)
        case .pickEffort(let id):
            pick(effort: id, in: shown)
        case .modelMenuOpened, .retryModels:
            // Card A42: the list of the engine, asked at each open (11.3),
            // for an agent that lists its models.
            let record = record(of: shown) ?? state(in: shown).chat
            guard listsModels(record, onHost: shown.hostID) else { return }
            askModels(shown, model: record.model)
            renderPane(slot)
        case .pickAccount(let name):
            // The owner confirms first: the sheet lists the costs (card A36a).
            var change = AccountChangeModel()
            change.from = record(of: shown)?.account ?? state(in: shown).chat.account
            change.to = name
            guard change.from != name else { return }
            accountChange = (shown, change)
            renderSheet()
        case .attach:
            chooseFiles { [weak self, weak slot] files in
                guard let self, let slot, self.slots[chatID] === slot else { return }
                for file in files { self.attach(file: file, to: shown) }
            }
        case .paste(let items):
            for item in items {
                switch item {
                case .file(let url): attach(file: url, to: shown)
                case .image(let data, let mediaType): attach(data, name: pastedName(in: shown), mediaType: mediaType, to: shown)
                }
            }
        case .removeAttachment(let id):
            let key = shown.attachmentKey
            guard attachments[key]?.contains(where: { $0.id == id }) == true else { return }
            releaseAttachment(id)
            attachments[key]?.removeAll { $0.id == id }
            if attachments[key]?.isEmpty == true { attachments[key] = nil }
            renderPane(slot)
        case .cancelQueued(let promptID):
            command("The prompt was not taken back", onHost: shown.hostID, in: shown) { try await $0.cancelPrompt(promptID, in: chatID) }
        case .steerQueued(let promptID):
            steerQueued(promptID, in: slot)
        case .dictate:
            // The text of this composer takes the keyboard: its chat is the
            // chat in front then, and the owner can type while he speaks.
            if !hasSheet, !otherSheetIsOpen(), let text = slot.pane.composerText, text.window != nil { text.window?.makeFirstResponder(text) }
            // Part 28: Bastion's dictation, on the host of this chat (no more the dictation of macOS).
            startDictation(in: slot)
        case .dictateDone:
            finishDictation(of: shown)
        case .dictateCancel:
            cancelDictation(of: shown)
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
            dataRevision[ChatKey(hostID: chat.hostID, chatID: chat.chatID)] = UUID()
            accountChange?.model.error = ""
            renderSheet()
            // A chat that waits at a limit goes on at once on the account
            // that the owner chose (CONTRACTS-6.md 9.2): the engine changes
            // the account and keeps `LIMIT_WAIT` until a turn starts.
            let waits = limitAccounts[chat.chatID] != nil
            let update = enqueue(on: connection, ofHost: chat.hostID) { _ = try await $0.updateChat(chat.chatID, account: account) }
            Task {
                do {
                    try await update.value
                    if waits {
                        do {
                            // It takes its place once the change is answered: it needs the change.
                            try await self.enqueue(on: connection, ofHost: chat.hostID) { try await $0.retryChat(chat.chatID) }.value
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

    private func setRestart(_ on: Bool, from line: LimitWaitModel, in slot: ChatPaneSlot) {
        let chat = slot.chat
        guard line.isEnabled, line.restartEnabled, line.goesOn != on,
              let drawn = line.restart, !drawn.chat.hasResetTooFar, let link = connection(chat.hostID) else { return }
        let call = enqueue(on: link, ofHost: chat.hostID, checking: { [weak self, weak slot] in
            guard let self, let slot, self.slots[chat.chatID] === slot, slot.pane.limit == line,
                  !self.limitBusy.contains(chat.chatID), !slot.pane.isHiddenOrHasHiddenAncestor,
                  let record = self.record(of: chat), record == drawn.chat else { return false }
            return self.restartTarget(chat, record: record, state: self.state(in: chat),
                                      defaultChoice: self.organization(of: chat)?.continueAtReset ?? "") == drawn
        }) { connection in
            guard let generation = connection.chatActionGeneration else { throw Unsent() }
            var request = BNCheckedChatAction()
            request.expected = drawn.chat
            request.continueAtReset = on
            try await connection.checkedChatAction(request, generation: generation)
        }
        Task {
            do { try await call.value }
            catch is Unsent { self.notice("The chat changed before its restart setting could be sent.") }
            catch {
                if self.slots[chat.chatID] === slot, slot.pane.limit?.restart == drawn {
                    self.fail("Couldn’t confirm the restart change", error, in: chat)
                } else {
                    self.notice("Couldn’t confirm the restart change after leaving the wait.")
                }
            }
        }
    }

    /// The line of the chat in front that waits at a limit.
    func send(_ action: LimitWaitAction) {
        guard let frontSlot else { return }
        send(action, in: frontSlot)
    }

    /// The line of a chat with a pane that waits at a limit. Its chat is
    /// the chat in front then.
    func send(_ action: LimitWaitAction, in slot: ChatPaneSlot) {
        let shown = slot.chat
        let drawn = slot.pane.limit
        bringInFront(slot)
        switch action {
        case .wait:
            // Nothing starts by itself (CONTRACTS-6.md 9.2): the line goes
            // until the chat waits at another reset.
            limitsHidden[shown.chatID] = max(record(of: shown)?.resetsAtMs ?? 0, state(in: shown).chat.resetsAtMs)
            renderPane(slot)
        case .goOn(let on):
            if let drawn { setRestart(on, from: drawn, in: slot) }
        case .continueOn(let account):
            guard !limitBusy.contains(shown.chatID), movedReason(of: shown) == nil else { return }
            guard let connection = connection(shown.hostID) else {
                fail("The chat did not change its account", "no connection to this host", in: shown)
                return
            }
            limitBusy.insert(shown.chatID)
            renderPane(slot)
            // The chat is on that account already (a change whose turn did
            // not start): only the turn is asked again.
            let current = record(of: shown)?.account ?? state(in: shown).chat.account
            // The change first, then the turn again (9.2). The turn takes its
            // place once the change is answered: it needs the change.
            let changes = account != current
            if changes { dataRevision[ChatKey(hostID: shown.hostID, chatID: shown.chatID)] = UUID() }
            let first =
                changes
                ? enqueue(on: connection, ofHost: shown.hostID) { _ = try await $0.updateChat(shown.chatID, account: account) }
                : enqueue(on: connection, ofHost: shown.hostID) { try await $0.retryChat(shown.chatID) }
            Task {
                do {
                    try await first.value
                    if changes { try await self.enqueue(on: connection, ofHost: shown.hostID) { try await $0.retryChat(shown.chatID) }.value }
                } catch {
                    self.fail("The chat did not go on with \(ChatAccounts.label(account).lowercased())", error, in: shown)
                }
                self.limitBusy.remove(shown.chatID)
                self.renderPane(of: shown)
            }
        }
    }

    /// Sends a prompt of the app itself to a chat of a workspace: the one
    /// on the screen, or a new one when the workspace has none (the button
    /// "Rebase", CONTRACTS-6.md section 6). False: the host refused, and
    /// the line above the composer says why.
    @discardableResult
    public func sendPrompt(_ text: String, inWorkspace workspaceID: String, onHost hostID: String) async -> Bool {
        // Card A945b: nothing is sent to a workspace that moves or moved
        // (CONTRACTS-8.md 7.12); the line above its composer says why.
        guard movedReason(ofWorkspace: workspaceID, onHost: hostID) == nil else { return false }
        var chatID = shown.flatMap { $0.workspaceID == workspaceID && $0.hostID == hostID ? $0.chatID : nil }
        if chatID == nil {
            chatID = await newChat(inWorkspace: workspaceID, onHost: hostID)
        }
        guard let chatID else { return false }
        guard let connection = connection(hostID) else {
            fail("The prompt was not sent", "no connection to this host")
            return false
        }
        var block = BNPromptBlock()
        block.text = text
        do {
            // Through the model of the chat on the screen, so the prompt
            // shows as "Sending" at once.
            if let model = slots[chatID]?.model, model.chatID == chatID {
                try await enqueue([block], through: model, on: connection, ofHost: hostID).value
                if let slot = slots[chatID], slot.model === model { stateChanged(slot, from: shellKey(slot)) }
            } else {
                _ = try await enqueue(on: connection, ofHost: hostID) { [block] in try await $0.sendPrompt([block], to: chatID) }.value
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
    /// draft stays as it is. Card A318: `steer`, as `send_prompt` takes it.
    private func sendPrompt(_ text: String, to chat: ShownChat, steer: Bool = false) {
        // Before the draft is cleared: the composer keeps a text this large
        // in its box (review finding 6).
        guard text.utf8.count <= Limits.promptTextMaxBytes else {
            fail("The prompt was not sent", "its text is larger than \(Limits.promptTextMaxBytes / 1024) KB", in: chat)
            return
        }
        let key = chat.attachmentKey
        let files = attachments[key] ?? []
        let data = files.first { dataTargets[$0.id] != nil }
        var blocks: [BNPromptBlock] = []
        if !text.isEmpty {
            var block = BNPromptBlock()
            block.text = text
            blocks.append(block)
        }
        for file in files {
            guard case .ready = file.state, let attachment = uploaded[file.id] else { continue }
            var block = BNPromptBlock()
            block.attachment = attachment
            blocks.append(block)
        }
        guard !blocks.isEmpty else { return }
        attachments[key] = nil
        if !files.isEmpty { sendingFiles[key, default: []].formUnion(files.map(\.id)) }
        setDraft("", of: chat.chatID)
        slots[chat.chatID]?.lastError = nil
        // The owner may have begun the next prompt while this one was on
        // its way. Both texts stay, apart, and the notice says so: neither
        // is lost, and they are not sent as one by surprise (review finding 12).
        let giveBack: @MainActor (_ reason: String) -> Void = { [weak self] reason in
            guard let self else { return }
            // A removed copy no longer owns files, even if the shared words can still be recovered.
            if !files.isEmpty, self.sendingFiles[key]?.isSuperset(of: files.map(\.id)) == true {
                self.finishSending(files, for: key)
                self.attachments[key] = files + (self.attachments[key] ?? [])
            }
            let since = self.draft(of: chat.chatID)
            let both = !text.isEmpty && !since.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            if both {
                self.setDraft(text + "\n\n" + since, of: chat.chatID)
            } else if !text.isEmpty {
                self.setDraft(text, of: chat.chatID)
            }
            let detail = both ? "\(reason). It is back in the box, above your new text" : reason
            if !files.isEmpty, self.slots[chat.chatID]?.chat != chat {
                self.notice("The prompt was not sent: \(detail)")
            } else {
                self.fail("The prompt was not sent", detail, in: chat)
            }
        }
        guard let slot = slots[chat.chatID], slot.chat == chat, let model = slot.model,
              model.chatID == chat.chatID, let connection = connection(chat.hostID) else {
            Task { giveBack("no connection to this host") }
            return
        }
        // Card A1201: the click is the start of `send` and `firstRow`.
        let promptID = BastionID.make()
        signposts[promptID] = ChatSignposts.begin(chatID: chat.chatID)
        // It shows as "Sending" once it leaves, before the host answers.
        let sent: Task<Void, any Error>
        if let data, let consent = dataTargets[data.id] {
            let receipt = SentDataChips.begin(promptID, in: self, slot: slot, link: connection, generation: consent.generation)
            // Repeat after older commands have left the queue. An account change can be ahead of us.
            sent = enqueue(through: model, on: connection, ofHost: chat.hostID) { [blocks] model in
                defer { receipt?.finish(promptID) }
                guard case .ready = data.state, self.uploaded[data.id] != nil,
                      self.dataTargets[data.id]?.target == consent.target, self.dataTarget() == consent.target,
                      consent.target.chat == chat, self.slots[chat.chatID]?.model === model else { throw Unsent() }
                try await model.sendWithDataAttachment(blocks, promptID: promptID, steer: steer, on: connection, generation: consent.generation)
                if let receipt, let chip = SentDataChip(data, uploaded: self.uploaded[data.id]) {
                    await receipt.confirm(chip, promptID: promptID)
                }
            }
        } else if !files.isEmpty {
            sent = enqueue(through: model, on: connection, ofHost: chat.hostID) { [blocks] model in
                guard self.connection(chat.hostID) === connection,
                      self.sendingFiles[key]?.isSuperset(of: files.map(\.id)) == true else { throw Unsent() }
                try await model.send(blocks, promptID: promptID, steer: steer)
            }
        } else {
            sent = enqueue(blocks, through: model, on: connection, ofHost: chat.hostID, promptID: promptID, steer: steer)
        }
        Task {
            do {
                try await sent.value
                self.finishSending(files, for: key)
                for file in files { self.releaseAttachment(file.id) }
            } catch {
                self.signposts.removeValue(forKey: promptID)?.endFailed()
                giveBack(data == nil ? Self.text(of: error) : "could not confirm delivery. Check the chat and remove or preview the Data attachment again")
            }
            if let slot = self.slots[chat.chatID], slot.model === model { self.stateChanged(slot, from: self.shellKey(slot)) }
        }
        renderPane(of: chat)
    }

    // MARK: - Attachments

    private func releaseAttachment(_ id: String) {
        uploads.removeValue(forKey: id)?.cancel()
        dataTargets[id] = nil
        uploaded[id] = nil
    }

    private func forgetAttachments(_ key: ChatKey) {
        for file in attachments.removeValue(forKey: key) ?? [] { releaseAttachment(file.id) }
        for id in sendingFiles.removeValue(forKey: key) ?? [] { releaseAttachment(id) }
    }

    // The owner may have sent another prompt while this one awaited its reply.
    private func finishSending(_ files: [ComposerAttachment], for key: ChatKey) {
        sendingFiles[key]?.subtract(files.map(\.id))
        if sendingFiles[key]?.isEmpty == true { sendingFiles[key] = nil }
    }

    /// Rejecting an older picker request must not release a newer one.
    func dataModelPick(_ model: String, in chat: ShownChat) -> @MainActor () -> Void {
        let key = ChatKey(hostID: chat.hostID, chatID: chat.chatID)
        let id = UUID()
        dataRevision[key] = id
        pendingDataModel[key] = (id, model)
        return { [weak self] in
            if self?.pendingDataModel[key]?.id == id { self?.pendingDataModel[key] = nil }
        }
    }

    func dataTarget() -> DataAgentTarget? {
        guard let chat = shown, chat == target(), !chat.hostID.isEmpty, !chat.workspaceID.isEmpty, !chat.chatID.isEmpty,
              !hasSheet, !otherSheetIsOpen(), !frontIsStale, chief.edits[chat.chatID] == nil,
              isReady(chat.hostID), !isBehind(ofChat: chat.chatID, onHost: chat.hostID),
              movedReason(of: chat) == nil, let link = connection(chat.hostID), let selection = selection(),
              selection.workspace.state == .ready, selection.workspace.workspaceID == chat.workspaceID,
              selection.hostID == chat.hostID, selection.project?.chief != true else { return nil }
        let machines = hosts()
        guard let host = machines.first(where: { $0.chip.id == chat.hostID }),
              machines.filter({ $0.chip.id == chat.hostID || $0.chip.name == host.chip.name }).count == 1,
              !host.work.isChiefWorkspace(chat.workspaceID),
              host.work.workspaces.filter({ $0.workspaceID == chat.workspaceID }) == [selection.workspace],
              let record = host.work.chats.first(where: { $0.chatID == chat.chatID }), record.workspaceID == chat.workspaceID,
              host.work.chats.filter({ $0.chatID == chat.chatID || ($0.workspaceID == chat.workspaceID && $0.title == record.title) }).count == 1,
              record.parentChatID.isEmpty, record.state == .idle, record.pendingApprovals == 0, record.queued == 0, !record.hasRetry,
              let agent = host.work.agents.first(where: { $0.agentID == record.agent }),
              host.work.agents.filter({ $0.agentID == record.agent }).count == 1,
              [.claude, .codex, .acp].contains(agent.kind)
        else { return nil }
        for label in [host.chip.name, record.title, record.agent, record.model] {
            guard !label.allSatisfy(\.isWhitespace), !label.contains(where: \.isNewline),
                  !DataExport.hasPrivateContent(label), !DataExport.unsafeForChat(label) else { return nil }
        }
        if let state = heldState(ofChat: chat.chatID, onHost: chat.hostID) {
            let held = state.chat
            guard held.chatID == record.chatID, held.workspaceID == record.workspaceID, held.parentChatID.isEmpty,
                  held.agent == record.agent, held.account == record.account, held.model == record.model,
                  held.nativeSessionID == record.nativeSessionID, held.createdMs == record.createdMs,
                  state.sessionState == .idle, state.lastSeq >= record.lastSeq, state.queue.isEmpty, state.approvals.isEmpty,
                  state.retry == nil, state.startSteps == nil else { return nil }
        }
        let key = ChatKey(hostID: chat.hostID, chatID: chat.chatID)
        if let requested = pendingDataModel[key] {
            guard record.model == requested.model else { return nil }
            pendingDataModel[key] = nil
        }
        return DataAgentTarget(chat: chat, link: ObjectIdentifier(link), machine: host.chip.name, title: record.title,
                               created: record.createdMs, session: record.nativeSessionID, agent: agent, account: record.account,
                               model: record.model, revision: dataRevision[key])
    }

    func attachData(_ file: DataAgentFile, to target: DataAgentTarget, generation: Int, current: @escaping @MainActor () -> Bool) throws {
        guard current(), dataTarget() == target else { throw DataAgentError.changed }
        guard !dataTargets.values.contains(where: { $0.target.chat.attachmentKey == target.chat.attachmentKey })
        else { throw DataAgentError.duplicate }
        let id = BastionID.make()
        dataTargets[id] = (target, generation)
        attachments[target.chat.attachmentKey, default: []].append(
            ComposerAttachment(id: id, database: file))
        renderPane(of: target.chat)
        uploads[id] = Task {
            await self.upload(Data(file.text.utf8), id: id, name: file.name, mediaType: file.mediaType, to: target.chat,
                              generation: generation, checking: { self.dataTargets[id]?.target == target && current() })
        }
    }

    static let tooLargeText = "Larger than \(Limits.attachmentMaxBytes / 1_048_576) MB"

    /// Files from the picker, a paste or a drop, for the chat in front.
    public func attach(files: [URL]) {
        guard let shown else { return }
        for file in files { attach(file: file, to: shown) }
    }

    private func pastedName(in chat: ShownChat) -> String {
        let count = (attachments[chat.attachmentKey] ?? []).filter { $0.name.hasPrefix("Pasted image") }.count
        return count == 0 ? "Pasted image.png" : "Pasted image \(count + 1).png"
    }

    func attach(file: URL, to chat: ShownChat) {
        let name = file.lastPathComponent
        let mediaType = AttachmentUpload.mediaType(forFileName: name)
        let values = try? file.resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey])
        let id = BastionID.make()
        var chip = ComposerAttachment(
            id: id, name: name, bytes: UInt64(max(0, values?.fileSize ?? 0)), isImage: mediaType.hasPrefix("image/"), state: .uploading(0))
        if values?.isDirectory == true {
            chip.state = .failed("A folder cannot be attached")
        } else if let size = values?.fileSize, size > Limits.attachmentMaxBytes {
            // A file that is too large is never read.
            chip.state = .failed(Self.tooLargeText)
        }
        attachments[chat.attachmentKey, default: []].append(chip)
        renderPane(of: chat)
        guard case .uploading = chip.state else { return }
        uploads[id] = Task {
            let read = await Task.detached { Result { try Data(contentsOf: file, options: .mappedIfSafe) } }.value
            guard !Task.isCancelled else { return }
            switch read {
            case .success(let data):
                self.change(id, in: chat) { $0.bytes = UInt64(data.count) }
                await self.upload(data, id: id, name: name, mediaType: mediaType, to: chat)
            case .failure(let error):
                self.uploads[id] = nil
                self.change(id, in: chat) { $0.state = .failed("Not read: \(error.localizedDescription)") }
            }
        }
    }

    private func attach(_ data: Data, name: String, mediaType: String, to chat: ShownChat) {
        let id = BastionID.make()
        attachments[chat.attachmentKey, default: []].append(
            ComposerAttachment(id: id, name: name, bytes: UInt64(data.count), isImage: mediaType.hasPrefix("image/"), state: .uploading(0)))
        renderPane(of: chat)
        uploads[id] = Task { await self.upload(data, id: id, name: name, mediaType: mediaType, to: chat) }
    }

    private func upload(_ data: Data, id: String, name: String, mediaType: String, to chat: ShownChat,
                        generation: Int? = nil, checking current: (@MainActor () -> Bool)? = nil) async {
        defer { uploads[id] = nil }
        guard data.count <= Limits.attachmentMaxBytes else {
            change(id, in: chat) { $0.state = .failed(Self.tooLargeText) }
            return
        }
        guard let connection = connection(chat.hostID) else {
            change(id, in: chat) { $0.state = .failed("No connection") }
            return
        }
        do {
            let attachment = try await AttachmentUpload.send(
                data, name: name, mediaType: mediaType, workspaceID: chat.workspaceID,
                through: { part in
                    try await self.enqueue(on: connection, ofHost: chat.hostID, checking: {
                        self.uploads[id] != nil && self.connection(chat.hostID) === connection && (current?() ?? true)
                    }) { link in
                        if let generation { return try await link.uploadDataAttachment(part, generation: generation) }
                        return try await link.uploadAttachment(part)
                    }.value
                },
                progress: { [weak self] share in
                    Task { @MainActor in
                        self?.change(id, in: chat) { chip in
                            // `complete` sets the chip, not the last share.
                            if case .uploading = chip.state, share < 1 { chip.state = .uploading(share) }
                        }
                    }
                })
            guard !Task.isCancelled else { return }
            if let generation {
                guard await connection.chatActionGeneration == generation, current?() == true else { throw Unsent() }
            }
            guard !Task.isCancelled, uploads[id] != nil else { return }
            uploaded[id] = attachment
            change(id, in: chat) { $0.state = .ready(path: attachment.path) }
        } catch {
            guard !Task.isCancelled else { return }
            if generation != nil {
                change(id, in: chat) { $0.state = .failed("Upload or chat changed. Remove and preview again.") }
                return
            }
            let text = Self.text(of: error)
            change(id, in: chat) { $0.state = .failed(text) }
            notice("\(name) was not uploaded: \(text)")
        }
    }

    private func change(_ id: String, in chat: ShownChat, _ change: (inout ComposerAttachment) -> Void) {
        let key = chat.attachmentKey
        guard let index = attachments[key]?.firstIndex(where: { $0.id == id }), var chip = attachments[key]?[index] else { return }
        change(&chip)
        attachments[key]?[index] = chip
        renderPane(of: chat)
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
        default: AppModel.text(of: error)
        }
    }

    /// Sends a command of a chat (`enqueue`). An error of the host shows
    /// above the composer of `chat` when it has a pane, else of the chat in
    /// front, with its text.
    func command(_ what: String, onHost hostID: String, in chat: ShownChat? = nil, _ run: @escaping @Sendable (isolated Connection) async throws -> Void) {
        guard let connection = connection(hostID) else {
            fail(what, "no connection to this host", in: chat)
            return
        }
        let call = enqueue(on: connection, ofHost: hostID, run)
        Task {
            do {
                try await call.value
            } catch {
                self.fail(what, error, in: chat)
            }
        }
    }

    /// A target changed before anything was sent. A lost reply must never be treated as this case.
    struct Unsent: Error {}

    /// Cards A929, A929b. Every call that a chat makes to its host goes
    /// through here, or through `enqueue(_:through:on:ofHost:)` for a
    /// prompt of a chat model, so the calls of a host leave in the order
    /// they were made: a "deny" after an "allow", a stop after a prompt
    /// (CONTRACTS.md 8.1: the host runs them in their order of arrival).
    /// The place is taken now, on the main actor. The call waits for the
    /// one before it on the same host to be sent, not answered, then goes.
    /// `run` runs on the connection: its first call on it puts the frame in
    /// the connection's queue before the connection does anything else.
    /// The task gives the answer. It runs at the priority of the caller, at
    /// least `.medium` (`callPriority`).
    func enqueue<T: Sendable>(
        on connection: Connection, ofHost hostID: String, checking current: (@MainActor () -> Bool)? = nil,
        _ run: @escaping @Sendable (isolated Connection) async throws -> T
    ) -> Task<T, any Error> {
        let (before, sent) = takePlace(ofHost: hostID)
        return Task(priority: Self.callPriority) {
            if let before { for await _ in before {} }
            // A Dashboard selection can change while an earlier command is waiting for its place.
            if let current, !current() {
                sent.finish()
                throw Unsent()
            }
            return try await Self.send(on: connection, run, sent: sent)
        }
    }

    /// Card A929b. A prompt through the model of its chat, which shows it
    /// as "Sending" at once, at its place in the queue of `hostID`. The
    /// model makes its call on the connection itself. A mark that the
    /// connection runs after that call tells the next call of the host
    /// that the prompt is sent: the mark leaves the main actor once the
    /// model waits for the connection, at the same priority (the actor runs
    /// the jobs of one priority in the order they came).
    func enqueue(
        _ blocks: [BNPromptBlock], through model: ChatModel, on connection: Connection, ofHost hostID: String, promptID: String = BastionID.make(),
        steer: Bool = false
    ) -> Task<Void, any Error> {
        enqueue(through: model, on: connection, ofHost: hostID) { try await $0.send(blocks, promptID: promptID, steer: steer) }
    }

    /// A call of a chat model (`call`, which makes its own call on the
    /// connection at once) at its place in the queue of `hostID`, as above.
    private func enqueue(
        through model: ChatModel, on connection: Connection, ofHost hostID: String, _ call: @escaping @MainActor (ChatModel) async throws -> Void
    ) -> Task<Void, any Error> {
        let (before, sent) = takePlace(ofHost: hostID)
        return Task(priority: Self.callPriority) {
            if let before { for await _ in before {} }
            // Its first step runs on the main actor after this one, which
            // goes into the call of the model up to the connection.
            Task { @MainActor in
                // A prompt shows as "Sending" now, before the host answers.
                if let slot = self.slots[model.chatID], slot.model === model { self.stateChanged(slot, from: self.shellKey(slot)) }
                await Self.mark(on: connection, sent: sent)
            }
            try await call(model)
        }
    }

    /// Card A318. The Steer button of a prompt of the queue: `steer_prompt`
    /// through the model of the chat, which takes the prompt out of its
    /// queue when the host gave it to the agent. An error shows above the
    /// composer, as the errors of the other buttons of the queue do.
    private func steerQueued(_ promptID: String, in slot: ChatPaneSlot) {
        let chat = slot.chat
        guard let model = slot.model, model.chatID == chat.chatID, let connection = connection(chat.hostID) else {
            fail("The prompt was not steered", "no connection to this host", in: chat)
            return
        }
        let steered = enqueue(through: model, on: connection, ofHost: chat.hostID) { try await $0.steer(promptID: promptID) }
        Task {
            do {
                try await steered.value
            } catch {
                self.fail("The prompt was not steered", error, in: chat)
            }
            if let slot = self.slots[chat.chatID], slot.model === model { self.stateChanged(slot, from: self.shellKey(slot)) }
        }
    }

    // MARK: - Signposts (card A1201)

    /// The `prompt` event of a prompt that this app sent: the end of `send`.
    private func endSend(_ promptID: String) {
        guard var marks = signposts[promptID], marks.send != nil else { return }
        marks.endSend()
        signposts[promptID] = marks.isOver ? nil : marks
    }

    /// The list of a chat put new rows in its table: the first row of the
    /// reply to a prompt is a row after the message of that prompt that is
    /// not a message of the owner nor a working row. Its arrival ends `firstRow`.
    func rowsDrawn(_ rows: [ChatRow], chatID: String) {
        for (promptID, var marks) in signposts where marks.chatID == chatID && marks.firstRow != nil {
            guard let message = rows.firstIndex(where: { $0.id == "prompt-\(promptID)" }) else { continue }
            let replied = rows[(message + 1)...].contains { row in
                switch row {
                case .user, .working: return false
                default: return true
                }
            }
            guard replied else { continue }
            marks.endFirstRow()
            signposts[promptID] = marks.isOver ? nil : marks
        }
    }

    /// Card A929. For each host, the call made last: its stream ends once
    /// it is sent.
    private var sending: [String: AsyncStream<Never>] = [:]

    /// Card A929b. The priority of a call of a host (`enqueue`): the
    /// caller's, at least `.medium`. Each call waits for the one before it,
    /// so a call made from a background task would hold every call after it
    /// at the pace of the background.
    private static var callPriority: TaskPriority { max(Task.currentPriority, .medium) }

    /// The next place in the queue of a host: the stream of the call before
    /// it (`nil`: none), and the end of its own stream.
    private func takePlace(ofHost hostID: String) -> (before: AsyncStream<Never>?, sent: AsyncStream<Never>.Continuation) {
        let before = sending[hostID]
        let (stream, sent) = AsyncStream<Never>.makeStream()
        sending[hostID] = stream
        return (before, sent)
    }

    /// Tells the next call that this one is sent, then sends it. Both on
    /// the connection, with no wait between: the next one cannot reach the
    /// connection before `run` has put its frame in the queue.
    private static func send<T: Sendable>(
        on connection: isolated Connection, _ run: @Sendable (isolated Connection) async throws -> T, sent: AsyncStream<Never>.Continuation
    ) async throws -> T {
        sent.finish()
        return try await run(connection)
    }

    private static func mark(on connection: isolated Connection, sent: AsyncStream<Never>.Continuation) {
        sent.finish()
    }

    /// A notice of the app that is not about one chat (a host that does
    /// not answer): the line above the composer of the chat in front, so
    /// the owner sees it. `chat`: about that chat, above its composer
    /// when it has a pane.
    func showNotice(_ text: String, in chat: ShownChat? = nil) {
        guard let slot = chat.flatMap({ slots[$0.chatID] }) ?? frontSlot else { return }
        slot.lastError = text
        renderPane(slot)
    }

    /// Card A1704b (CONTRACTS-17.md 4.3 rule 3). The notice of a machine that
    /// does not answer, above the composer of the chat in front as
    /// `showNotice`, with the button "Connect again" while it is the line and
    /// the machine is in `unanswered`. False with no chat in front (a first
    /// run): nothing here shows it.
    @discardableResult
    func showNotice(_ notice: UnansweredNotice) -> Bool {
        guard let slot = frontSlot else { return false }
        slot.lastError = notice.text
        slot.unanswered = notice
        renderPane(slot)
        return true
    }

    /// Card A1704b. The machines that do not answer now, each with the state
    /// of its button, and what the button does. A line of a machine that is
    /// not among them (it answers now) goes. The owner draws the panes next.
    func showUnanswered(_ notices: [String: UnansweredNotice], connectAgain: @escaping @MainActor (String) -> Void) {
        unanswered = notices
        self.connectAgain = connectAgain
        for slot in slots.values {
            guard let shown = slot.unanswered, notices[shown.hostID] == nil else { continue }
            if slot.lastError == shown.text { slot.lastError = nil }
            slot.unanswered = nil
        }
    }

    func fail(_ what: String, _ error: any Error, in chat: ShownChat? = nil) {
        // A command whose task was cancelled (its view went) failed for nobody.
        if error is CancellationError { return }
        fail(what, Self.text(of: error), in: chat)
    }

    func fail(_ what: String, _ message: String, in chat: ShownChat? = nil) {
        let text = "\(what): \(message)"
        showNotice(text, in: chat)
        notice(text)
    }

    /// True when a chat pane shows `text` above its composer: the app then
    /// shows no toast of it as well.
    func showsNotice(_ text: String) -> Bool {
        slots.values.contains { $0.pane.notice == text }
    }
}
