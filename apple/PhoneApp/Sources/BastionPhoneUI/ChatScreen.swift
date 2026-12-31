import BastionKit
import SwiftUI

// Screen 2 (card A701): a chat with an approval, `v15-chat.png` on a phone.

private typealias C = PhoneTheme.Color
private typealias K = PhoneTheme.Chat
private typealias H = PhoneTheme.Head
private typealias A = PhoneTheme.Approval

/// What the chat of a host adds to the sample: its values and its actions.
struct ChatLive {
    var values: ChatValues
    var actions: ChatActions
}

struct ChatScreen: View {
    var workspace: PhoneWorkspace = PhoneSample.chatWorkspace
    var tabs = PhoneChatSample.tabs
    var blocks = PhoneChatSample.blocks
    /// The model and the effort that the composer shows.
    var model = PhoneChatSample.model
    var effort = PhoneChatSample.effort
    var onBack: () -> Void = {}
    var onTerminal: () -> Void = {}
    /// Nil for the sample of card A701: nothing is live then.
    var live: ChatLive? = nil
    /// What the field holds when the screen opens, and whether the line of a
    /// failed send shows: for the pictures of the states of the composer.
    var draft: (text: String, failed: Bool) = ("", false)
    /// Card A2803: a dictation of the chat as the pictures draw it.
    var dictationPicture: DictationPicture? = nil

    /// "+" asked the host for a chat and waits for it.
    @State private var making = false
    /// Why the last "+" made no chat, until the next tap of a tab or of "+".
    @State private var makeFailure: String?
    /// One more each time "+" made a chat: the composer takes the keyboard.
    @State private var madeChats = 0
    /// The sheet of the workspace's chats, from the title.
    @State private var showingChats = false
    /// The chat was just made on the screen before (a workspace with no chat):
    /// the composer takes the keyboard when it opens.
    var focusOnOpen = false
    /// Card A1901. The retry line of the sample, for its picture; a chat of
    /// a host takes `values.retry`. `retryNow` is the clock of its countdown,
    /// and `retryOpen` shows its tries.
    var retry: RetryRow? = nil
    var retryNow: @Sendable () -> Date = { Date() }
    var retryOpen = false
    /// The pictures: the pills of steps that start open, and the steps shown in them.
    var openSteps: Set<String> = []
    /// A block of a step pushed full screen.
    @State private var step: PhoneStepDetail?
    @AppStorage(PhoneStepGroup.thoughtsKey, store: PhoneStepGroup.openStore) private var showsThoughts: Bool?
    /// The pull request of the workspace, in the Chats sheet: a host's chat only.
    var ship: PhoneShipEntry? = nil
    var changes: PhoneChangesEntry? = nil
    var counts: PhoneShipTrack.Changes? = nil
    var preview: PhoneChangesPreview? = nil
    var agentCalls: (@MainActor () -> PhoneAgentCalls?)? = nil
    var artifacts: (@MainActor (PhoneAgentCalls) -> PhoneArtifacts?)? = nil
    var accountWait: PhoneChatLimit?
    @Environment(\.phoneShipRoute) private var shipRoute
    @State private var pendingArchive: PhoneArchiveTarget?

    /// Part 30 (CONTRACTS-30.md 11.1): a thread of Chief, the level of the
    /// workspace for the chip of the head, and the strip over the composer,
    /// with its clock. A chat of a host takes them from its values.
    var thread = false
    var chiefWorkBar: PhoneChiefWorkBar?
    var level: BNWorkspaceLevel? = nil
    var stage: PhoneStageChip? = nil
    var strip: [ChiefStripRow] = []
    var stripNow: @Sendable () -> Date = { Date() }
    /// A picture of a draft of the strip in the field.
    var editing: ChiefStripRow? = nil

    /// The level sheet is open.
    @State private var showingLevel = false
    /// The height of the screen above the keyboard: the strip takes a share of it at most.
    @State private var height: CGFloat = 0
    @State private var pull = ChatPullProgress()
    @State private var pullBlocked = false
    @Environment(\.phoneDrawerMenu) private var drawerMenu
    @Environment(\.phoneRailCovered) private var railCovered
    @Environment(\.phoneCommandOpen) private var openCommands
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var pullTarget: PhoneSlashTarget? {
        guard let live, enabled, !thread, drawerMenu != nil, openCommands != nil, !voiceOver, scenePhase == .active,
              !pullBlocked, !making, !showingChats, !showingLevel, step == nil, pendingArchive == nil else { return nil }
        // The slash menu already checks the exact active chat, host, connection and workspace.
        return live.actions.slashTarget(live.values)
    }

    private func replyPages() -> PhoneArtifacts? {
        guard scenePhase == .active, !railCovered, enabled, !thread, !making, !showingChats, !showingLevel,
              step == nil, pendingArchive == nil, let calls = agentCalls?() else { return nil }
        return artifacts?(calls)
    }

    private var hidesThoughts: Bool { live != nil && showsThoughts == false }

    private var stepRoute: PhoneAttachmentTarget.Route? {
        live.map { .init(recordID: $0.values.recordID ?? "", workspaceID: workspace.id, chatID: $0.values.chatID) }
    }

    var body: some View {
        let dock = live.flatMap(PhoneApprovalDock.init)
        let thought = step?.thoughtID == nil ? nil : step?.current(in: blocks, on: stepRoute, hidesThoughts: hidesThoughts)
        let info = dock == nil && !thread ? live.flatMap { ship?.bar?($0.values) } : nil
        let track = shipRoute != nil && PhoneCompactProgress.fits(height: height) ? info?.progress : nil
        VStack(spacing: 0) {
            if railCovered {
                head(hasTrack: track != nil)
                    .accessibilityRepresentation { EmptyView() }
            } else {
                head(hasTrack: track != nil)
            }
            if thread, let chiefWorkBar {
                chiefWorkBar.disabled(railCovered || !enabled || scenePhase != .active)
            }
            if let track, let info {
                PhoneTrackButton(progress: track) { openShip(.ship(info.target.id), from: info) }
            }
            if let row = live?.values.hostRow {
                HostRowSlot { PairedHostRowView(row: row, actions: hostActions) }
            }
            if let banner = live?.values.newerHost {
                HostRowSlot { NewerHostBar(banner: banner, close: hostActions.closeNewer) }
            }
            if live.map({ PhoneChatStarter.shows($0.values) }) != true {
                ChatList(blocks: hidesThoughts ? blocks.compactMap(PhoneStepGroup.withoutThoughts) : blocks,
                         live: live, dockedID: dock?.entryID, openSteps: openSteps, showsThoughts: !hidesThoughts, preview: preview,
                         replyPages: replyPages)
                    .frame(minHeight: 0, maxHeight: .infinity)
                    .overlay(alignment: .top) { fade(from: .bottom, to: .top, height: K.fadeTop) }
                    .overlay(alignment: .bottom) { fade(from: .top, to: .bottom, height: K.fade) }
                    .offset(y: pull.contentY(reduceMotion: reduceMotion))
            }
            if let retry = live.map(\.values.retry) ?? retry {
                RetryLineBar(retry: retry, now: retryNow, open: retryOpen)
            }
            if live?.values.catchingUp == true { CatchingUpBar() }
            if dock == nil, !thread, !railCovered, enabled, scenePhase == .active,
               !showingChats, !showingLevel, step == nil, !making, pendingArchive == nil {
                accountWait
            }
            if let dock {
                // Keep the chat mounted without offering the covered
                // approval to VoiceOver while inspecting the agent.
                Group {
                    if railCovered && !enabled {
                        dock.accessibilityRepresentation { EmptyView() }
                            .accessibilityHidden(true)
                    } else {
                        dock
                    }
                }
                .id(dock.key)
                .frame(maxHeight: height > 0 ? height * PhoneTheme.ChiefStrip.tallest : nil)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, PhoneTheme.Composer.side)
                .padding(.bottom, PhoneTheme.Composer.bottom)
            } else if let info, shipRoute != nil {
                PhoneShipBar(info: info, availableHeight: height) { sheet in
                    openShip(sheet, from: info)
                }
                .id(info.checks?.id)
            }
            Composer(
                model: model, effort: effort, live: live, draft: draft, focusRequests: madeChats, picture: dictationPicture,
                strip: live?.values.strip ?? strip, stripNow: stripNow, height: height, editing: editing, changes: changes,
                creating: making, holdHost: {
                    // The account-wait route supplies the visible chat and its live model.
                    guard !railCovered, !showingChats, !showingLevel, step == nil, pendingArchive == nil, dock == nil,
                          let accountWait, accountWait.active() else { return nil }
                    return accountWait.model
                }, openChats: { showingChats = true })
                .id(PhoneGitKey(recordID: live?.values.recordID ?? "", workspaceID: workspace.id))
                .background {
                    if !thread, live != nil {
                        GeometryReader { proxy in
                            Color.clear.preference(
                                key: PhoneRailComposerFrames.self,
                                value: [proxy.frame(in: .named(PhoneDrawerSwipeFrames.space))])
                        }
                        .allowsHitTesting(false)
                    }
                }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .environment(\.chatPullTarget, pullTarget)
        .onPreferenceChange(ChatPullBlocked.self) { pullBlocked = $0 }
        .onPreferenceChange(ChatPullProgress.self) { progress in
            guard pull != progress else { return }
            withAnimation(!reduceMotion && progress.distance == 0 ? PhoneTheme.PullSearch.settle : nil) {
                pull = progress
            }
        }
        .overlay(alignment: .top) { ChatPullPill(progress: pull) }
        .background(
            GeometryReader { proxy in
                Color.clear
                    .onAppear { height = proxy.size.height }
                    .onChange(of: proxy.size.height) { height = proxy.size.height }
            }
        )
        .background(C.bg.ignoresSafeArea())
        .phoneKeepsSwipeBack()
        .sheet(isPresented: $showingLevel) {
            LevelSheet(
                values: LevelSheetValues(workspace: workspace.name, level: level ?? .youSteer),
                pick: { [actions = live?.actions] level in try await actions?.setLevel(level) })
        }
        // Keep the live draft and transcript mounted while the rail owns accessibility.
        .accessibilityElement(children: railCovered ? .ignore : .contain)
        .accessibilityHidden(railCovered)
        .accessibilityIdentifier(thread ? ChiefPhoneID.thread : "screen.chat")
        .onAppear { if focusOnOpen && madeChats == 0 { madeChats = 1 } }
        .sheet(isPresented: $showingChats, onDismiss: {
            // The chat goes away once archived. Let the root keep the preview and Undo alive.
            if let pendingArchive {
                self.pendingArchive = nil
                shipRoute?(.archive(pendingArchive))
            }
        }) {
            chatsSheet.environment(\.phoneShipRoute, { sheet in
                guard case .archive(let target) = sheet else { return }
                pendingArchive = target
                showingChats = false
            })
            .environment(\.phoneReviewRoute, PhoneReviewRoute(
                showing: { key in
                    showingChats && live?.values.recordID == key.recordID && workspace.id == key.workspaceID
                },
                open: { key, chat in
                    guard showingChats, let live, live.values.recordID == key.recordID, workspace.id == key.workspaceID else { return }
                    showingChats = false
                    if live.values.chatID != chat { live.actions.selectChat(chat) }
                }))
        }
        .environment(\.phoneOpenStep, { requested in
            var selection = requested
            if selection.thoughtID != nil {
                guard !hidesThoughts else { return }
                selection.route = stepRoute
            }
            step = selection
        })
        .navigationDestination(item: $step) { selection in
            if selection.thoughtID == nil {
                PhoneStepDetailScreen(detail: selection).phoneHidesNavigationBar()
            } else if selection == step, let thought {
                PhoneStepDetailScreen(detail: thought).phoneHidesNavigationBar()
            }
        }
        .onChange(of: step?.thoughtID != nil && thought == nil) { _, invalid in
            if invalid { step = nil }
        }
    }

    /// The host is not current: no new chat.
    private var addOff: Bool { live.map { ChatScreen.isWaiting($0.values) } ?? false }

    private func openShip(_ sheet: PhoneRootSheet, from info: PhoneShipBar.Info) {
        guard let values = live?.values, let current = ship?.bar?(values), current.target == info.target,
              current.stage == info.stage, current.number == info.number else { return }
        shipRoute?(sheet)
    }

    private func head(hasTrack: Bool) -> ChatHead {
        let open: @MainActor () -> Void = { showingChats = true }
        // A thread of Chief: its title only shows, and it has no new chat (Chief's list makes threads).
        return ChatHead(
            workspace: workspace, tabs: tabs, onBack: onBack, onTerminal: onTerminal, onTitle: thread ? nil : open,
            onCompose: thread ? nil : addChat, composeOff: making || addOff, thread: thread, level: thread ? nil : level,
            openLevel: { showingLevel = true }, stage: thread || hasTrack ? nil : stage)
    }

    private var chatsSheet: ChatsSheet {
        var select: (@MainActor (PhoneChatTab) -> Void)?
        if let pick = selectTab {
            select = { tab in
                pick(tab)
                showingChats = false
            }
        }
        let terminal: @MainActor () -> Void = {
            showingChats = false
            onTerminal()
        }
        return ChatsSheet(
            workspace: workspace, tabs: tabs, select: select, add: addChat, adding: making, addOff: addOff,
            failure: makeFailure.map(ChatScreen.newChatFailedLine), openTerminal: terminal, ship: ship, changes: changes,
            projectID: live?.values.projectID, counts: counts, agentCalls: agentCalls, artifacts: artifacts)
    }

    /// The buttons of the row of a host do what they do on the list; the
    /// chat stays open.
    private var hostActions: WorkspacesActions { live?.actions.hostRow ?? .none }

    private var selectTab: (@MainActor (PhoneChatTab) -> Void)? {
        guard let live else { return nil }
        return {
            makeFailure = nil
            Self.select($0, values: live.values, actions: live.actions)
        }
    }

    /// "+": one chat at a time; the new chat comes on screen with the keyboard.
    private var addChat: (@MainActor () -> Void)? {
        guard let live else { return nil }
        return {
            guard !making, !Self.isWaiting(live.values) else { return }
            making = true
            makeFailure = nil
            Task {
                do {
                    try await live.actions.newChat()
                    showingChats = false
                    madeChats += 1
                } catch {
                    makeFailure = PhoneCreateError.of(error).message
                }
                making = false
            }
        }
    }
}

/// Holds the row of a host in the column. A text that wraps reports, at no
/// width at all, one line for each letter: the screen would then be asked to
/// be as high as that. At no width the slot asks the row for its size at the
/// width it likes, and so is only as high as the row is.
private struct HostRowSlot: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let row = subviews.first else { return .zero }
        let usable = (proposal.width ?? 0) > 1
        let size = row.sizeThatFits(usable ? ProposedViewSize(width: proposal.width, height: nil) : .unspecified)
        return CGSize(width: proposal.width ?? size.width, height: size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(width: bounds.width, height: nil))
    }
}

// MARK: The chat of a host (card A722)

extension ChatScreen {
    /// The host as a line names it (`PhoneCreateError.hostName`).
    static func hostName(_ name: String) -> String { PhoneCreateError.hostName(name) }

    /// The line under the field when a send did not reach the host (the
    /// lead's words), for a host with no name.
    static let sendFailedLine = sendFailedLine(host: "")

    /// The line under the field when a send did not reach the host `host`.
    static func sendFailedLine(host: String) -> String { "Your message did not reach \(hostName(host)). Try again." }

    /// The line under the tabs when "+" made no chat: the host's reason.
    static func newChatFailedLine(_ reason: String) -> String {
        "No chat was started: \(reason)."
    }

    /// The line in the composer when a pick of a menu did not reach the host.
    static func pickFailedLine(model: Bool, _ reason: String) -> String {
        "The \(model ? "model" : "effort") was not changed: \(reason)."
    }

    /// The line in the composer when Stop was tapped while the host is not
    /// connected (`ChatValues.connected`): nothing was sent. For a host with
    /// no name.
    static let stopFailedLine = stopFailedLine(host: "")

    /// The line in the composer when Stop was tapped while the host `host` is not connected.
    static func stopFailedLine(host: String) -> String { "The turn was not stopped: \(PhoneCreateError.notConnected(host).message)." }

    /// The chat of a host (9.1, 9.3): the same views as the sample, from
    /// `values`, with `actions`. `CatchingUpBar` (card A708) shows above the
    /// composer while `values.catchingUp`; Send and the buttons of an
    /// approval (`ApprovalButtons(chatID:request:catchingUp:answering:answerFailed:answer:)`,
    /// card A716, for an approval whose `request` is set, with its
    /// `answering` and `answerFailed`) are off then. The stop
    /// button shows in place of Send while `values.running`. The back button
    /// calls `actions.back`, the terminal button `actions.openTerminal`.
    /// A tap on a tab calls `actions.selectChat`; the top of the list calls
    /// `actions.loadOlder` while `values.hasOlder`. Each control calls the
    /// static function below that holds its rule; the view holds no rule of
    /// its own. Text of the host is drawn from `PhoneRun` values only
    /// (`ChatText.runs`). `PhoneRoot` (card A708) calls
    /// `PhoneModel.watchChat` when this screen opens and `unwatchChat` when
    /// it closes. The init of card A701 above stays for the pictures.
    /// What only a tap shows is in the Simulator tests of card A718:
    /// `a718_simSendButtonSends`, `a718_simStopButtonStops`,
    /// `a718_simChatTabSwitches`, `a718_simOlderEventsLoad`.
    /// Part 30: `stripNow` is the clock of the strip (a picture pins it), and
    /// `editing` a draft of the strip in the field, for a picture.
    init(
        values: ChatValues, actions: ChatActions, focusOnOpen: Bool = false, stripNow: @escaping @Sendable () -> Date = { Date() },
        editing: ChiefStripRow? = nil, stage: PhoneStageChip? = nil, ship: PhoneShipEntry? = nil, changes: PhoneChangesEntry? = nil,
        counts: PhoneShipTrack.Changes? = nil, preview: PhoneChangesPreview? = nil,
        agentCalls: (@MainActor () -> PhoneAgentCalls?)? = nil,
        artifacts: (@MainActor (PhoneAgentCalls) -> PhoneArtifacts?)? = nil, accountWait: PhoneChatLimit? = nil,
        chiefWorkBar: PhoneChiefWorkBar? = nil
    ) {
        self.chiefWorkBar = chiefWorkBar
        self.focusOnOpen = focusOnOpen
        self.stripNow = stripNow
        self.editing = editing
        self.stage = stage
        self.ship = ship
        self.changes = changes
        self.counts = counts
        self.preview = preview
        self.agentCalls = agentCalls
        self.artifacts = artifacts
        self.accountWait = accountWait
        workspace = values.workspace
        tabs = values.tabs
        blocks = values.blocks
        model = values.model
        effort = values.effort
        // The actions run on the main actor, as every button of a view does.
        onBack = { MainActor.assumeIsolated { actions.back() } }
        onTerminal = { MainActor.assumeIsolated { actions.openTerminal() } }
        live = ChatLive(values: values, actions: actions)
        thread = values.thread
        level = values.level
        strip = values.strip
    }

    /// True while the screen waits for the host (section 10): the chat
    /// catches up, or the row of a host that cannot be reached shows over
    /// the last state. Send and the buttons of an approval are off then.
    static func isWaiting(_ values: ChatValues) -> Bool {
        values.catchingUp || values.hostRow != nil
    }

    /// True when Send is on for `text` (9.1, section 10): the text holds
    /// more than white space, the chat does not catch up, the row of a host
    /// does not show, and the chat does not run. Card A318: a chat that runs
    /// and has `steer` takes it too, into the turn that runs.
    /// A ready file also counts. A pending or failed chip holds the entire prompt.
    static func canSend(_ text: String, values: ChatValues, files: [BNAttachment]? = []) -> Bool {
        guard let files, !isWaiting(values), !values.running || values.steers else { return false }
        return files.isEmpty ? !text.allSatisfy(\.isWhitespace) : files.count <= PhoneAttachments.maximumFiles(for: text)
    }

    /// The stop button shows in place of Send: the chat runs, and it cannot
    /// steer or the box is empty (card A318, as the Mac's composer).
    static func showsStop(_ text: String, values: ChatValues, hasFiles: Bool = false) -> Bool {
        values.running && (!values.steers || (!hasFiles && text.allSatisfy(\.isWhitespace)))
    }

    /// Send of the composer with `text`: when `canSend`, calls
    /// `actions.send(text)` once and answers true (the composer then empties
    /// itself; a throw leaves the text and shows the error); else calls
    /// nothing and answers false.
    static func send(_ text: String, values: ChatValues, actions: ChatActions, files: [BNAttachment] = []) async throws -> Bool {
        guard canSend(text, values: values, files: files) else { return false }
        if files.isEmpty {
            try await actions.send(text)
        } else {
            guard let target = actions.attachmentTarget, target.route.chatID == values.chatID,
                  target.route.workspaceID == values.workspace.id else { return false }
            try await target.send(text, files)
        }
        return true
    }

    /// The stop button: calls `actions.stop()` once when `values.running`
    /// and `values.connected`, else nothing.
    static func stop(values: ChatValues, actions: ChatActions) {
        if values.running && values.connected { actions.stop() }
    }

    /// A tap on a tab: that chat, unless it is on screen already.
    static func select(_ tab: PhoneChatTab, values: ChatValues, actions: ChatActions) {
        if !tab.selected { actions.selectChat(tab.id) }
    }

    /// The top of the list is in view: older events load once, when the chat
    /// has some and none are on their way.
    static func loadOlder(values: ChatValues, actions: ChatActions) {
        if values.hasOlder && !values.loadingOlder { actions.loadOlder() }
    }

    /// Card A2803 (CONTRACTS-28.md 4.1 and 4.3). Why the mic of the composer
    /// is off now, for VoiceOver; nil when a tap dictates. It is off while
    /// the composer is off (`isWaiting`), while a talk runs (one mic), and
    /// while a dictation of another chat runs.
    static func micOff(values: ChatValues, actions: ChatActions) -> String? {
        guard let dictation = actions.dictation else { return "There is no mic here." }
        if values.catchingUp { return "Off while the chat catches up." }
        if isWaiting(values) { return "Off until \(hostName(values.workspace.machine.name)) is connected." }
        if actions.talking() { return "Off while a talk runs." }
        if dictation.isRunning { return "Off while you dictate in another chat." }
        return nil
    }

    /// A tap on the mic: a dictation into `target`, the field of the chat on
    /// screen, on the connection of its host. Nothing while the mic is off.
    static func dictate(values: ChatValues, actions: ChatActions, target: DictationTarget) {
        guard micOff(values: values, actions: actions) == nil, let dictation = actions.dictation else { return }
        dictation.start(key: values.chatID, target: target, connect: actions.dictationHost)
    }
}

/// What the composer keeps for each chat while the screen lives: the text
/// that was typed, the line of a failed send, the send that is on its way
/// and the stop that was asked. Everything is by chat: a text typed for one
/// chat is never sent to another, and a tab that is left and come back to
/// loses nothing. A value, so that a test calls every rule.
@MainActor
struct ChatComposer {
    private var drafts: [String: String] = [:]
    // A disappearing strip can leave its text in the field. Only a later
    // ordinary edit makes that text eligible for navigation recovery.
    private var chiefText: Set<String> = []
    private var failed: Set<String> = []
    private var refusals: [String: String] = [:]
    private var sending: Set<String> = []
    private var stopAsked: Set<String> = []
    private var stopFailed: Set<String> = []
    /// Card A2803: the line of the last dictation of a chat that failed.
    private var dictationFailures: [String: String] = [:]

    /// An empty composer, or one that holds `text` for `chat` (and shows the
    /// line of a failed send): the pictures.
    init(chat: String = "", text: String = "", failed isFailed: Bool = false) {
        if !text.isEmpty { drafts[chat] = text }
        if isFailed { failed.insert(chat) }
    }

    func text(of chat: String) -> String { drafts[chat] ?? "" }
    func showsError(chat: String) -> Bool { failed.contains(chat) }
    func refusal(chat: String) -> String? { refusals[chat] }
    func isSending(chat: String) -> Bool { sending.contains(chat) }
    private func ordinary(chat: String, hasFiles: Bool) -> Bool {
        !hasFiles && !isSending(chat: chat) && !showsError(chat: chat)
            && editingDraft(chat: chat) == nil && !chiefText.contains(chat)
    }

    func ordinaryText(chat: String, hasFiles: Bool) -> String? {
        guard ordinary(chat: chat, hasFiles: hasFiles), dictationFailure(chat: chat) == nil else { return nil }
        return text(of: chat)
    }

    mutating func restore(_ saved: String, chat: String, hasFiles: Bool) {
        // A tab can receive the dictation error while its text is with the
        // draft owner. Restore the words without clearing that error.
        guard ordinary(chat: chat, hasFiles: hasFiles), text(of: chat).isEmpty else { return }
        drafts[chat] = saved
    }

    mutating func draftPrompt(_ choice: ChatDraftStarter, in live: ChatLive, hasFiles: Bool, blocked: Bool) -> Bool {
        let values = live.values
        guard !blocked, ordinaryText(chat: values.chatID, hasFiles: hasFiles) == "",
              values.draftStarters.contains(choice),
              PhoneChatStarter.canSend(values, route: live.actions.attachmentTarget?.route, composer: self, hasFiles: hasFiles),
              live.actions.canDraftPrompt(values, choice) else { return false }
        edit(choice.prompt, chat: values.chatID)
        return true
    }

    func stopWasAsked(chat: String) -> Bool { stopAsked.contains(chat) }
    /// Stop was tapped while the host was not connected: `stopFailedLine` shows.
    func showsStopError(chat: String) -> Bool { stopFailed.contains(chat) }

    /// The field of `chat` was edited: the line of its failed send goes,
    /// and so does the line of a dictation that failed.
    mutating func edit(_ text: String, chat: String) {
        if edits[chat] == nil { chiefText.remove(chat) }
        drafts[chat] = text.isEmpty ? nil : text
        failed.remove(chat)
        refusals[chat] = nil
        dictationFailures[chat] = nil
    }

    /// Card A2803. Why the last dictation of `chat` ended before its words
    /// came, until the next edit or dictation (CONTRACTS-28.md 4.2).
    func dictationFailure(chat: String) -> String? { dictationFailures[chat] }

    /// A dictation of `chat` starts: the line of the last one goes.
    mutating func dictationStarted(chat: String) {
        dictationFailures[chat] = nil
    }

    /// The dictation of `chat` ended with `failure`: it shows under its text.
    mutating func dictationFailed(chat: String, _ failure: String) {
        dictationFailures[chat] = failure
    }

    /// The field that a dictation of `chat` writes in: the draft of that
    /// chat in `composer`, also once another chat is on screen, so the
    /// words go to the chat where the tap was.
    static func dictationTarget(chat: String, in composer: Binding<ChatComposer>) -> DictationTarget {
        DictationTarget(read: { composer.wrappedValue.text(of: chat) }, write: { composer.wrappedValue.edit($0, chat: chat) })
    }

    /// Send is on for `chat`: `ChatScreen.canSend`, and no send of this chat
    /// is on its way.
    func canSend(chat: String, values: ChatValues, files: [BNAttachment]? = []) -> Bool {
        !sending.contains(chat) && ChatScreen.canSend(text(of: chat), values: values, files: files)
    }

    /// A tap on Send: the text to send, and the chat is sending; or nil
    /// (nothing to send, or a send is on its way: a second tap sends nothing).
    mutating func begin(chat: String, values: ChatValues, files: [BNAttachment]? = []) -> String? {
        guard canSend(chat: chat, values: values, files: files) else { return nil }
        sending.insert(chat)
        return text(of: chat)
    }

    /// The send of `sent` ended. Delivered: the field empties, unless the
    /// owner typed on meanwhile. Not delivered: the text stays, the line
    /// shows, and Send is on again.
    mutating func finish(chat: String, sent: String, delivered: Bool, refusal: String? = nil) {
        sending.remove(chat)
        refusals[chat] = delivered ? nil : refusal
        if delivered {
            failed.remove(chat)
            if drafts[chat] == sent { drafts[chat] = nil }
        } else {
            failed.insert(chat)
        }
    }

    /// A tap on Stop: one interrupt, and no other until the state of the
    /// chat changes (`stateChanged`). With the host not connected nothing is
    /// sent, the line of `showsStopError` shows, and Stop stays on.
    mutating func stop(chat: String, values: ChatValues, actions: ChatActions) {
        guard values.running, !stopAsked.contains(chat) else { return }
        guard values.connected else {
            stopFailed.insert(chat)
            return
        }
        stopFailed.remove(chat)
        stopAsked.insert(chat)
        ChatScreen.stop(values: values, actions: actions)
    }

    /// The state of `chat` changed: Stop may ask again.
    mutating func stateChanged(chat: String) {
        stopAsked.remove(chat)
        stopFailed.remove(chat)
    }

    /// The host of `chat` is connected again: the line of a stop that could
    /// not leave goes.
    mutating func connected(chat: String) {
        stopFailed.remove(chat)
    }

    // MARK: The strip of Chief (card A3011, CONTRACTS-30.md 10.3 rules 2 and 3)

    /// A draft of Chief in the field of a chat, and its text as Chief wrote it.
    struct DraftEdit: Equatable, Sendable {
        var actionID: String
        var original: String
    }

    private var edits: [String: DraftEdit] = [:]
    private var decisions: [String: ChiefStripRowState] = [:]

    /// The draft whose text is in the field of `chat`, if any.
    func editingDraft(chat: String) -> DraftEdit? { edits[chat] }

    /// Edit: the draft's text takes the field of `chat`, which is now bound
    /// to that draft until it is sent, the edit is closed, or the chat changes.
    mutating func beginEdit(_ row: ChiefStripRow, chat: String) {
        chiefText.insert(chat)
        edits[chat] = DraftEdit(actionID: row.id, original: row.text)
        drafts[chat] = row.text.isEmpty ? nil : row.text
        failed.remove(chat)
    }

    /// The edit of `chat` ends. `clear`: its text leaves the field too (it
    /// was sent, the owner closed the edit, or he went to another chat);
    /// else it stays, as his own.
    mutating func endEdit(chat: String, clear: Bool) {
        guard edits.removeValue(forKey: chat) != nil else { return }
        if clear { drafts[chat] = nil }
    }

    /// Ends an edit after `decide_chief_action(SEND)` succeeded, clearing the
    /// composer text if it still matches what was sent even if an earlier
    /// `chief_action_upserted(DONE)` already removed `edits[chat]`.
    mutating func finishEditSend(chat: String, sentText: String) {
        edits.removeValue(forKey: chat)
        if drafts[chat] == sentText {
            drafts[chat] = nil
        }
    }

    /// Send of the draft in the field of `chat`: its action, and the text to
    /// send in place of Chief's, nil when the owner did not change it (the
    /// prompt is then Chief's, 5.2 step 5). Nil when no draft is in the
    /// field, or the field holds only white space.
    func draftSend(chat: String) -> (actionID: String, text: String?)? {
        guard let edit = edits[chat] else { return nil }
        let text = text(of: chat)
        guard !text.allSatisfy(\.isWhitespace) else { return nil }
        return (edit.actionID, text == edit.original ? nil : text)
    }

    /// Where the decision of a row is.
    func stripState(_ id: String) -> ChiefStripRowState { decisions[id] ?? .idle }

    /// A row in this state takes a decision: none is on its way, and none was taken.
    static func isFree(_ state: ChiefStripRowState) -> Bool {
        switch state {
        case .idle, .failed: true
        case .sending, .done: false
        }
    }

    /// The state of each row of `rows`.
    func stripStates(_ rows: [ChiefStripRow]) -> [String: ChiefStripRowState] {
        Dictionary(uniqueKeysWithValues: rows.map { ($0.id, stripState($0.id)) })
    }

    /// A tap on Undo, Send or Drop: true when the decision may go, and the
    /// row says "Sending…"; false while a decision of the row is on its way
    /// or was taken, so a double tap sends once.
    mutating func beginDecision(_ id: String, _ decision: BNChiefDecisionKind) -> Bool {
        switch decisions[id] {
        case .sending?, .done?: return false
        default:
            decisions[id] = .sending(decision)
            return true
        }
    }

    /// The host answered: the row says what was done until it leaves the
    /// strip; or it refused, and the row says why with its buttons on again.
    mutating func endDecision(_ id: String, _ decision: BNChiefDecisionKind, failure: String?) {
        decisions[id] = failure.map { .failed(decision, $0) } ?? .done(decision)
    }

    /// The rows of the strip are now `ids`: what is kept of the rows that
    /// left goes (except decisions still in flight so tab switches cannot
    /// permit a double send), and an edit whose draft left ends with its text kept.
    mutating func stripChanged(_ ids: Set<String>) {
        decisions = decisions.filter { id, state in
            if case .sending = state { return true }
            return ids.contains(id)
        }
        for (chat, edit) in edits where !ids.contains(edit.actionID) { edits[chat] = nil }
    }
}

/// Where the owner is in the list, and the three rules of the list: the
/// newest stays in view while the owner is at the bottom; nothing moves
/// while the owner reads older events; after older events load, the row that
/// was read stays where it was. A value with no view in it.
struct ChatScroll {
    private(set) var visible: Set<String> = []

    mutating func appeared(_ id: String) { visible.insert(id) }
    mutating func disappeared(_ id: String) { visible.remove(id) }

    /// Another chat took the list (a tab): it goes to its newest, as a chat
    /// that opens, and stays there while its rows settle, until the owner
    /// scrolls (card A718 round two: the list kept the place of the chat
    /// before, and with the keyboard up the newest stayed hidden).
    private(set) var goesToNewest = false

    /// `ownerScrollIsSeen`: the system tells when the owner scrolls (iOS 18,
    /// `ownerScrolled`). Without that nothing could end the go, and rule 2
    /// would break, so on iOS 17 a change of chat changes nothing here.
    mutating func chatChanged(ownerScrollIsSeen: Bool) {
        guard ownerScrollIsSeen else { return }
        visible = []
        goesToNewest = true
    }

    /// True where `onScrollPhaseChange` exists (iOS 18, macOS 15).
    static var ownerScrollIsSeen: Bool {
        if #available(iOS 18, macOS 15, *) { true } else { false }
    }

    /// The owner moved the list himself.
    mutating func ownerScrolled() {
        goesToNewest = false
    }

    /// The owner is at the bottom: the newest block is in view (or nothing
    /// was in view yet, as when the chat opens).
    func atBottom(newest: String?) -> Bool {
        guard let newest, !visible.isEmpty else { return true }
        return visible.contains(newest)
    }

    /// Rule 1 and 2: the list moves to the newest only when it changed and
    /// the owner was at the bottom.
    static func follow(atBottom: Bool, newestChanged: Bool) -> Bool {
        atBottom && newestChanged
    }

    /// Rule 1 for the owner's own message: the list goes to it wherever the
    /// owner was, because he just sent it (card A718: in the Simulator the
    /// keyboard hid the bottom, so the list was not "at the bottom" and the
    /// sent message stayed out of view).
    /// `ownerSent`: the newest block is a new message of the owner.
    static func follow(atBottom: Bool, newestChanged: Bool, ownerSent: Bool) -> Bool {
        ownerSent || follow(atBottom: atBottom, newestChanged: newestChanged)
    }

    /// The first of `ids` that is in view: the row that the owner reads at
    /// the top.
    func topVisible(in ids: [String]) -> String? {
        ids.first { visible.contains($0) }
    }

    /// Rule 3: older events were put before `oldFirst`. The row to bring back
    /// to the top: the one that was read, else the one that was first. Nil
    /// when nothing was put before it.
    static func keepPlace(oldFirst: String?, ids: [String], reading: String?) -> String? {
        guard let oldFirst, let index = ids.firstIndex(of: oldFirst), index > 0 else { return nil }
        if let reading, ids.contains(reading) { return reading }
        return oldFirst
    }
}

extension ChatScreen {
    /// A strip that goes from clear to `bg`, `from` its clear side `to` its
    /// solid side.
    fileprivate func fade(from clear: UnitPoint, to solid: UnitPoint, height: CGFloat) -> some View {
        LinearGradient(colors: [C.bg.opacity(0), C.bg], startPoint: clear, endPoint: solid)
            .frame(height: height)
            .allowsHitTesting(false)
    }
}

// MARK: Head and tabs

// MARK: The list

private struct ChatList: View {
    var blocks: [PhoneChatEntry]
    var live: ChatLive?
    var dockedID: String?
    var openSteps: Set<String> = []
    var showsThoughts: Bool
    @AppStorage(PhoneStepGroup.openKey, store: PhoneStepGroup.openStore) private var opensTools: Bool?
    @AppStorage(PhoneChatEntry.timesKey, store: PhoneStepGroup.openStore) private var showsTimes: Bool?

    var preview: PhoneChangesPreview?
    let replyPages: @MainActor () -> PhoneArtifacts?
    @State private var artifact: PhoneArtifacts.Visit?
    @State private var changes: (id: PhoneChangesPreview.ID, summary: PhoneChangesSummary)?
    @State private var sheet: PhoneChangesEntry?
    @Environment(\.scenePhase) private var phase

    private var fileLinks: PhoneStepFileLinks? {
        guard phase == .active, let preview, let steps = preview.steps, let changes,
              preview.id == changes.id, steps.owner == changes.summary.stepOwner, !changes.summary.stepFiles.isEmpty
        else { return nil }
        return PhoneStepFileLinks(files: changes.summary.stepFiles) { [sheet = $sheet, reader] link in
            let id = UUID()
            guard sheet.wrappedValue == nil,
                  let entry = steps.entry(for: link, preview: preview.entry, visit: id, visible: { reader.visit == id })
            else { return }
            reader.visit = id
            sheet.wrappedValue = entry
        }
    }

    private func closeStep() {
        reader.visit = nil
        if sheet?.step != nil { sheet = nil }
    }

    /// Where the owner is in the list (the rules are `ChatScroll`'s).
    // Row appearances happen during lazy layout. Recording them must not ask the
    // same stack to lay itself out again while the user is dragging.
    @MainActor private final class Reader {
        var scroll = ChatScroll()
        // A binding captured before presentation can still return its pre-tap
        // value during the sheet's first layout. Check the live visit instead.
        var visit: UUID?
    }
    @State private var reader = Reader()
    @State private var atTop = false

    private var working: String? { live.flatMap { PhoneWorkingLine.label(for: $0.values, showsThoughts: showsThoughts) } }

    var body: some View {
        let target = phase == .active && sheet == nil && blocks.contains(where: { !$0.artifactPaths.isEmpty })
            ? replyPages()?.target : nil
        let selection = $artifact
        ScrollViewReader { proxy in
            ScrollView {
                // A chat of a host makes its rows when they come near; the
                // sample is drawn as the approved picture.
                if live != nil {
                    LazyVStack(alignment: .leading, spacing: 0) { rows(target) }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, PhoneTheme.Metric.side)
                        .padding(.top, K.listTop)
                        .padding(.bottom, K.listBottom)
                        .background(alignment: .top) {
                            if #unavailable(iOS 18, macOS 15) {
                                Color.clear.frame(height: 0)
                                    .onGeometryChange(for: Bool.self) {
                                        ChatPullSearch.atTop($0.frame(in: .scrollView(axis: .vertical)).minY)
                                    } action: { atTop = $0 }
                            }
                        }
                        // The history of a chat that opens lands whole, at
                        // the end of its replay: it fades in, in place.
                        .animation(.easeOut(duration: K.landFade)) { $0.opacity(blocks.isEmpty && working == nil ? 0 : 1) }
                } else {
                    VStack(alignment: .leading, spacing: 0) { rows(nil) }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, PhoneTheme.Metric.side)
                        .padding(.top, K.listTop)
                        .padding(.bottom, K.listBottom)
                }
            }
            .environment(\.phoneStepFiles, fileLinks)
            .transcriptAnchor(live: live != nil)
            .scrollDismissesKeyboard(.interactively)
            .modifier(ChatPullGesture(transcriptAtTop: atTop))
            .preference(key: ChatPullBlocked.self, value: sheet != nil || artifact != nil)
            // The newest stays in view while the owner is at the bottom (it
            // is asked before the change: the new row is not in view yet).
            .onChange(of: blocks.last, initial: true) { old, new in
                guard live != nil, let new else { return }
                let owner = if case .owner = new.block { new.id != old?.id } else { false }
                let atBottom = reader.scroll.goesToNewest || reader.scroll.atBottom(newest: old?.id)
                if ChatScroll.follow(atBottom: atBottom, newestChanged: true, ownerSent: owner) {
                    proxy.scrollTo(new.id, anchor: .bottom)
                }
            }
            .onChange(of: working != nil) { _, shown in
                guard shown, let last = blocks.last?.id, reader.scroll.atBottom(newest: last) else { return }
                proxy.scrollTo(last, anchor: .bottom)
            }
            .task(id: preview?.id) {
                changes = nil
                guard let preview, let summary = await preview.read(), !Task.isCancelled else { return }
                changes = (preview.id, summary)
            }
            .sheet(item: $sheet, onDismiss: { reader.visit = nil }) {
                PhoneChangesSheet(entry: $0, title: $0.step == nil ? "Changes" : "File changes")
            }
            .sheet(item: selection) { visit in
                PhoneArtifactsSheet(visit: visit, selection: selection, latest: replyPages)
                    .id(visit.id)
            }
            .onChange(of: target) { if artifact?.source.target != target { artifact = nil } }
            .onChange(of: preview?.steps?.owner) { closeStep() }
            .onChange(of: preview?.id) {
                closeStep()
                if let sheet, sheet.source() == nil { self.sheet = nil }
            }
            .onChange(of: phase) { if phase != .active { closeStep() } }
            .onDisappear { closeStep(); artifact = nil }
            .onChange(of: changes?.id) { _, shown in
                guard shown != nil, let last = blocks.last?.id, reader.scroll.atBottom(newest: last) else { return }
                proxy.scrollTo(last, anchor: .bottom)
            }
            // Another chat opens at its newest (`ChatScroll.chatChanged`).
            .onChange(of: live?.values.chatID) { _, _ in reader.scroll.chatChanged(ownerScrollIsSeen: ChatScroll.ownerScrollIsSeen) }
            // So does the history that lands after the replay: its rows
            // settle at the newest, with no step.
            .onChange(of: blocks.isEmpty) { wasEmpty, isEmpty in
                if live != nil, wasEmpty, !isEmpty { reader.scroll.chatChanged(ownerScrollIsSeen: ChatScroll.ownerScrollIsSeen) }
            }
            // While the new chat settles (its rows get their real heights, a
            // bar comes and goes), it stays at its newest until the owner
            // touches the list.
            .keepsNewest(while: { reader.scroll.goesToNewest }, last: blocks.last?.id, proxy: proxy, atTop: $atTop) {
                reader.scroll.ownerScrolled()
            }
            // Older events came in above: the row that was read stays.
            .onChange(of: blocks.first?.id) { old, _ in
                guard live != nil else { return }
                let ids = blocks.map(\.id)
                if let place = ChatScroll.keepPlace(oldFirst: old, ids: ids, reading: reader.scroll.topVisible(in: ids)) {
                    proxy.scrollTo(place, anchor: .top)
                }
            }
        }
    }

    @ViewBuilder private func rows(_ target: PhoneArtifacts.Target?) -> some View {
        if let live, live.values.hasOlder || live.values.loadingOlder {
            OlderRow(values: live.values, actions: live.actions)
        }
        let activity = working
        let waiting = live.map { PhoneApprovalDock.locked($0.values) } ?? false
        if blocks.isEmpty, let activity { PhoneWorkingLine(label: activity) }
        ForEach(Array(blocks.enumerated()), id: \.element.id) { index, entry in
            VStack(alignment: .leading, spacing: K.blockGap) {
                if entry.id == dockedID {
                    PhoneApprovalDock.marker
                } else {
                    BlockRow(
                        id: entry.id, block: entry.block, chatID: live?.values.chatID ?? "", waiting: waiting,
                        answer: live?.actions.answer, live: live != nil, recordID: live?.values.recordID ?? "",
                        openSteps: live == nil ? openSteps : [], openTools: live != nil && opensTools == true,
                        attachmentNames: live?.values.attachmentNames[entry.id] ?? [], reply: entry.reply,
                        turnEnd: entry.turnEnd, showTimes: live == nil || (showsTimes != false && entry.hasPromptTime)
                    )
                    .equatable()
                    if let target, !entry.artifactPaths.isEmpty {
                        PhoneReplyArtifacts(entry: entry) { page in
                            guard phase == .active, sheet == nil, artifact == nil else { return }
                            artifact = replyPages()?.open(page, from: target)
                        }
                    }
                }
                if !waiting, !entry.commandApprovals.isEmpty, case .tool(_, _, let steps) = entry.block {
                    ForEach(steps) { step in
                        if let result = entry.commandApprovals[step.id] {
                            PhoneApprovalOutcome(result: result, command: step.input)
                                .accessibilityIdentifier("approval.outcome." + step.id)
                        }
                    }
                }
                if index == blocks.indices.last, let preview, let changes, preview.id == changes.id {
                    PhoneChangesCard(summary: changes.summary) {
                        guard sheet == nil, artifact == nil, preview.entry.source() != nil else { return }
                        sheet = preview.entry
                    }
                }
                if index == blocks.indices.last, let activity { PhoneWorkingLine(label: activity) }
            }
            .padding(.top, gap(before: index))
            .onAppear { reader.scroll.appeared(entry.id) }
            .onDisappear { reader.scroll.disappeared(entry.id) }
        }
    }

    /// 28 above a message of the owner and above the answer after it, 14
    /// between the blocks of one answer. Part 30: a prompt of another author
    /// opens a turn as the owner's does.
    private func gap(before index: Int) -> CGFloat {
        guard index > 0 else { return 0 }
        if Self.isPrompt(blocks[index].block) || Self.isPrompt(blocks[index - 1].block) { return K.turnGap }
        return K.blockGap
    }

    private static func isPrompt(_ block: PhoneBlock) -> Bool {
        switch block {
        case .owner, .authored: true
        default: false
        }
    }
}

extension View {
    /// Live chats already follow the newest row explicitly on iOS 18. Anchoring
    /// lazy height estimates too can keep the list resizing during a large-text replay.
    @ViewBuilder fileprivate func transcriptAnchor(live: Bool) -> some View {
        if #available(iOS 18, macOS 15, *), live {
            // Keep short transcripts against the composer without moving the viewport.
            defaultScrollAnchor(.bottom, for: .alignment)
        } else {
            defaultScrollAnchor(.bottom)
        }
    }

    /// While `on`, each change of the height of the content or of the list
    /// goes to `last`; the owner's own scroll calls `touched`. Before iOS 18
    /// nothing is added (`ChatScroll.chatChanged` sets nothing there).
    @ViewBuilder fileprivate func keepsNewest(
        while on: @escaping () -> Bool, last: String?, proxy: ScrollViewProxy, atTop: Binding<Bool>, touched: @escaping () -> Void
    ) -> some View {
        if #available(iOS 18, macOS 15, *) {
            onScrollGeometryChange(for: CGSize.self, of: { CGSize(width: $0.containerSize.height, height: $0.contentSize.height) }) { _, _ in
                if on(), let last { proxy.scrollTo(last, anchor: .bottom) }
            }
            // Observe the scroll view itself. Measuring the lazy stack during a drag can re-enter layout.
            .onScrollGeometryChange(for: Bool.self) { geometry in
                ChatPullSearch.atTop(-geometry.contentOffset.y - geometry.contentInsets.top)
            } action: { _, top in atTop.wrappedValue = top }
            .onScrollPhaseChange { _, phase in
                if phase == .interacting { touched() }
            }
        } else {
            self
        }
    }
}

/// The top of the list: older events load when it comes into view, when a
/// page has come in and the row is still in view, or on a tap.
private struct OlderRow: View {
    var values: ChatValues
    var actions: ChatActions

    var body: some View {
        Button { ChatScreen.loadOlder(values: values, actions: actions) } label: {
            HStack(spacing: K.toolGap) {
                if values.loadingOlder {
                    ProgressView().controlSize(.small).tint(C.mute)
                }
                Text(values.loadingOlder ? "Loading earlier messages…" : "Earlier messages")
                    .phoneFont(K.endSize)
                    .foregroundStyle(C.mute)
            }
            .frame(maxWidth: .infinity, minHeight: PhoneTheme.Metric.tap)
            .contentShape(Rectangle())
        }
        .buttonStyle(PhonePlainStyle())
        .disabled(values.loadingOlder)
        .padding(.bottom, K.blockGap)
        .onAppear { ChatScreen.loadOlder(values: values, actions: actions) }
        .onChange(of: values.loadingOlder) { _, loading in
            if !loading { ChatScreen.loadOlder(values: values, actions: actions) }
        }
        .accessibilityIdentifier("chat.older")
    }
}

/// One block of the list. It is redrawn only when its block, its chat or
/// `waiting` changes: a text that streams redraws its own block.
private struct BlockRow: View, Equatable {
    var id: String
    var block: PhoneBlock
    var chatID: String
    /// The screen waits for the host: the buttons of an approval are off.
    var waiting: Bool
    var answer: (@MainActor @Sendable (String, String, BNApprovalOption, String) -> Void)?
    var live: Bool
    var recordID: String
    var openSteps: Set<String>
    var openTools: Bool
    var attachmentNames: [String]
    var reply: String?
    var turnEnd: TurnEndRow?
    var showTimes: Bool

    nonisolated static func == (left: BlockRow, right: BlockRow) -> Bool {
        left.id == right.id && left.block == right.block && left.chatID == right.chatID && left.waiting == right.waiting && left.live == right.live
            && left.recordID == right.recordID && left.openSteps == right.openSteps && left.openTools == right.openTools
            && left.attachmentNames == right.attachmentNames && left.reply == right.reply
            && left.turnEnd == right.turnEnd && left.showTimes == right.showTimes
    }

    var body: some View {
        switch block {
        case .agentText(let runs):
            // One piece of code is a block of its own, however it was
            // written: a fence of one line looks as a fence of ten.
            if case .code(let code)? = runs.first, runs.count == 1 {
                CodeBlock(code: code)
            } else {
                PhoneFlowText(runs: runs, compact: live)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        case .agentList(let items):
            VStack(alignment: .leading, spacing: K.itemGap) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .firstTextBaseline, spacing: 0) {
                        Text("•")
                            .phoneFont(K.textSize)
                            .foregroundStyle(C.faint)
                            .frame(width: K.bulletIndent, alignment: .leading)
                            .accessibilityHidden(true)
                        PhoneFlowText(runs: item, compact: live)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        case .tool(let title, let status, let steps):
            PhoneStepsView(
                title: title, status: status, steps: steps, open: openSteps.contains(id), shown: openSteps,
                openTools: openTools)
                .id([recordID, chatID, id])
        case .turnEnd(let parts):
            if let reply {
                HStack(spacing: K.endGap) {
                    PhoneReplyCopy(reply: reply, write: PhoneStepDetailScreen.copy)
                        .id(chatID)
                        .accessibilityIdentifier("reply.copy." + id)
                    caption(parts)
                }
            } else {
                caption(parts)
            }
        case .owner(let time, let text):
            OwnerMessage(time: showTimes ? time : "", text: text, attachmentNames: attachmentNames)
        case .authored(let prompt):
            AuthoredMessage(prompt: prompt, showTime: showTimes)
        case .approval(let approval):
            ApprovalCard(approval: approval, chatID: chatID, catchingUp: waiting, answer: answer)
        }
    }

    @ViewBuilder private func caption(_ parts: [String]) -> some View {
        if let turnEnd {
            let text = turnEnd.phoneCaption(showTimes: showTimes)
            if !text.isEmpty {
                HStack(spacing: K.endGap) {
                    if !chatID.isEmpty { AgentMark.machine(chatID).accessibilityHidden(true) }
                    Text(verbatim: text)
                        .phoneFont(K.endSize)
                        .foregroundStyle(turnEnd.isError ? C.del : C.faint)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: text))
                .accessibilityIdentifier("reply.meta." + id)
            }
        } else if showTimes {
            TurnEnd(parts: parts)
        }
    }
}

extension TurnEndRow {
    func phoneCaption(showTimes: Bool) -> String {
        var caption = model
        if showTimes {
            if !time.isEmpty { caption += caption.isEmpty ? time : " at \(time)" }
            if !duration.isEmpty {
                caption += caption.isEmpty ? "Worked for \(duration)" : ", worked for \(duration)"
            }
        }
        if let status, !status.isEmpty { caption += caption.isEmpty ? status : ". \(status)" }
        return caption
    }
}

/// A block of code of the agent: its own lines, on the wash of the command
/// box of the approval. A long line wraps; a long block scrolls inside the
/// list with the list.
struct CodeBlock: View {
    var code: String

    var body: some View {
        Text(verbatim: code)
            .phoneFont(A.commandSize, mono: true)
            .foregroundStyle(C.text)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(A.boxInside)
            .background(RoundedRectangle(cornerRadius: A.boxRadius, style: .continuous).fill(C.surface))
            .overlay(
                RoundedRectangle(cornerRadius: A.boxRadius, style: .continuous)
                    .strokeBorder(C.line, lineWidth: PhoneTheme.Metric.hairline)
            )
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: "Code: " + code))
    }
}

private struct TurnEnd: View {
    var parts: [String]

    var body: some View {
        HStack(spacing: K.endGap) {
            ForEach(Array(parts.enumerated()), id: \.offset) { index, part in
                if index > 0 { Text("·") }
                Text(part).lineLimit(1)
            }
        }
        .phoneFont(K.endSize)
        .foregroundStyle(C.faint)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: parts.joined(separator: ", ")))
    }
}

struct OwnerMessage: View {
    var time: String
    var text: String
    var attachmentNames: [String]

    var spoken: String {
        let files = attachmentNames.map { "Attachment, \($0)" }
        return (["You", time, text].filter { !$0.isEmpty } + files).joined(separator: ", ")
    }

    var body: some View {
        // A bubble at the right that hugs a short message, the time under it.
        VStack(alignment: .trailing, spacing: K.ownerHeadToText) {
            VStack(alignment: .leading, spacing: K.ownerHeadToText) {
                if !text.isEmpty || attachmentNames.isEmpty {
                    Text(text)
                        .phoneFont(K.ownerSize, lineHeight: K.ownerLine)
                        .foregroundStyle(C.text)
                }
                ForEach(Array(attachmentNames.enumerated()), id: \.offset) { _, name in
                    Label { Text(verbatim: name) } icon: { Image(systemName: "paperclip") }
                        .phoneFont(K.ownerSize)
                        .foregroundStyle(C.soft)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, K.bubbleSide)
            .padding(.vertical, K.bubbleVertical)
            .background(RoundedRectangle(cornerRadius: K.bubbleRadius, style: .continuous).fill(C.raised))
            if !time.isEmpty {
                Text(time)
                    .phoneFont(K.ownerHeadSize)
                    .foregroundStyle(C.faint)
            }
        }
        .padding(.leading, K.bubbleLead)
        .frame(maxWidth: .infinity, alignment: .trailing)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: spoken))
    }
}

// MARK: The approval

private struct ApprovalCard: View {
    var approval: PhoneApproval
    var chatID: String
    var catchingUp: Bool
    /// Nil in the sample: its two buttons answer nothing.
    var answer: (@MainActor @Sendable (String, String, BNApprovalOption, String) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            title
            Text(approval.detail)
                .phoneFont(A.detailSize)
                .foregroundStyle(C.soft)
                .padding(.top, A.detailTop)
                .frame(maxWidth: .infinity, alignment: .leading)
            CommandBox(command: approval.command)
                .padding(.top, A.boxTop)
            buttons
                .padding(.top, A.buttonsTop)
        }
        .padding(A.inside)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: A.radius, style: .continuous).fill(C.approvalFill))
        .overlay(
            RoundedRectangle(cornerRadius: A.radius, style: .continuous)
                .strokeBorder(C.approvalBorder, lineWidth: A.border)
        )
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var buttons: some View {
        if let answer, let request = approval.request {
            ApprovalButtons(
                chatID: chatID, request: request, catchingUp: catchingUp, answering: approval.answering,
                answerFailed: approval.answerFailed, answer: answer)
        } else {
            ApprovalButtons()
        }
    }

    /// "Run a command on" and the machine, in one line. When the line does
    /// not fit, the machine goes to a line of its own: "Run a command on" is
    /// never cut.
    private var title: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: A.titleGap) {
                run
                machine
            }
            VStack(alignment: .leading, spacing: A.detailTop) {
                run
                machine
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var run: some View {
        HStack(spacing: A.titleGap) {
            Image(systemName: "apple.terminal")
                .phoneFont(A.icon)
                .foregroundStyle(C.orange)
                .accessibilityHidden(true)
            Text("Run a command on")
                .phoneFont(A.titleSize)
                .foregroundStyle(C.soft)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var machine: some View {
        PhoneMachineName(
            machine: approval.machine, size: A.titleSize, dot: A.dot, gap: A.dotGap, weight: .medium, color: C.text)
    }
}

private struct CommandBox: View {
    var command: String

    @Environment(\.dynamicTypeSize) private var setting

    private var text: some View {
        (Text("$ ").foregroundStyle(C.mute) + Text(command).foregroundStyle(C.text))
            .phoneFont(A.commandSize, mono: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    var body: some View {
        // A long command wraps. Above six lines the box scrolls.
        ViewThatFits(in: .vertical) {
            text
            ScrollView { text }
        }
        .frame(maxHeight: A.boxMaxLines * lineHeight)
        .padding(A.boxInside)
        .background(RoundedRectangle(cornerRadius: A.boxRadius, style: .continuous).fill(C.bg))
        .overlay(
            RoundedRectangle(cornerRadius: A.boxRadius, style: .continuous)
                .strokeBorder(C.line, lineWidth: PhoneTheme.Metric.hairline)
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "Command: " + command))
    }

    /// One line of the command at the setting of the person.
    private var lineHeight: CGFloat {
        PhoneTheme.naturalLine(A.commandSize, mono: true, factor: PhoneTheme.factor(setting))
    }
}

/// Two buttons in a row: the first has `share` of the width, and is never
/// narrower than its own content; the second has the rest. Both are as high
/// as the higher of the two.
struct PhoneSplitLayout: Layout {
    var share: CGFloat
    var gap: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard subviews.count == 2 else { return .zero }
        let ideal = subviews.map { $0.sizeThatFits(.unspecified).width }.reduce(gap, +)
        let width = proposal.width ?? ideal
        let columns = columns(width: width, subviews: subviews)
        let height = zip(subviews, columns).map { $0.sizeThatFits(ProposedViewSize(width: $1, height: nil)).height }.max()
        return CGSize(width: width, height: height ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 2 else { return }
        var x = bounds.minX
        for (subview, width) in zip(subviews, columns(width: bounds.width, subviews: subviews)) {
            subview.place(
                at: CGPoint(x: x, y: bounds.minY), anchor: .topLeading,
                proposal: ProposedViewSize(width: width, height: bounds.height))
            x += width + gap
        }
    }

    private func columns(width: CGFloat, subviews: Subviews) -> [CGFloat] {
        let first = max(width * share, subviews[0].sizeThatFits(.unspecified).width)
        return [first, max(0, width - first - gap)]
    }
}

// `ApprovalButtons` (the buttons above, card A716) is in `Chat/ApprovalButtons.swift`.

// MARK: The composer

private struct Composer: View {
    @Environment(PhoneChatDrafts.self) private var savedDrafts: PhoneChatDrafts?
    @State private var draftVisit: PhoneChatDrafts.Visit?
    @State private var draftOrigins: [String: PhoneChatDrafts.Target] = [:]
    var model: String
    var effort: String
    /// Nil in the sample: Send and the field do nothing else than show.
    var live: ChatLive?
    /// One more each time "+" made a chat: the field takes the keyboard.
    var focusRequests = 0
    /// Card A2803: a dictation as the pictures draw it, with no mic.
    var picture: DictationPicture?

    /// What is typed, sent and stopped for each chat (`ChatComposer`).
    @State private var composer: ChatComposer
    let changes: PhoneChangesEntry?
    @State private var attachments = PhoneAttachments()
    @FocusState private var focused: Bool
    @Environment(\.phoneDrawerVisible) private var drawerVisible
    @Environment(\.phoneDrawerHold) private var holdDrawer
    let creating: Bool
    let holdHost: @MainActor () -> PhoneModel?
    @Environment(\.isEnabled) private var enabled
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @State private var hold = PhoneHoldDictation()
    let openChats: () -> Void
    @Environment(\.phoneShipRoute) private var shipRoute
    @State private var slashDismissed = false
    @State private var slashSheet: PhoneSlashSheet?
    /// What the two menus offer for the chat on screen: nil while it loads.
    @State private var loadedChoices: PhoneChoices?
    private var choices: PhoneChoices? {
        guard let source = loadedChoices?.source else { return loadedChoices }
        return live?.actions.choicesCurrent(source) == true ? loadedChoices : nil
    }
    /// Why the list of the menus did not come.
    @State private var loadFailure: String?
    private var choicesFailure: String? {
        if loadedChoices != nil && choices == nil { return "The conversation or Mac changed" }
        return loadFailure
    }
    /// A pick on its way: the menu shows it until the host has it.
    @State private var pickedModel: String?
    @State private var pickedEffort: String?
    /// Why the last pick did not reach the host.
    @State private var pickFailure: String?
    @State private var startingChat = false
    @State private var showingSettings = false
    @State private var preferredModel: NewChatModel?
    @Environment(\.dynamicTypeSize) private var setting
    private typealias Z = PhoneTheme.Composer
    private typealias S = PhoneTheme.ChiefStrip

    /// Part 30. The strip of Chief over the composer, its clock, and the
    /// height of the screen, of which it takes a share at most.
    var strip: [ChiefStripRow] = []
    var stripNow: @Sendable () -> Date = { Date() }
    @Environment(\.chiefStripClock) private var stripClock
    var height: CGFloat = 0

    init(
        model: String, effort: String, live: ChatLive?, draft: (text: String, failed: Bool), focusRequests: Int = 0,
        picture: DictationPicture? = nil, strip: [ChiefStripRow] = [], stripNow: @escaping @Sendable () -> Date = { Date() },
        height: CGFloat = 0, editing: ChiefStripRow? = nil, changes: PhoneChangesEntry? = nil,
        creating: Bool, holdHost: @escaping @MainActor () -> PhoneModel?, openChats: @escaping () -> Void
    ) {
        self.model = model
        self.effort = effort
        self.live = live
        self.focusRequests = focusRequests
        self.picture = picture
        self.strip = strip
        self.stripNow = stripNow
        self.height = height
        self.changes = changes
        self.creating = creating
        self.holdHost = holdHost
        self.openChats = openChats
        var composer = ChatComposer(chat: live?.values.chatID ?? "", text: draft.text, failed: draft.failed)
        // A picture of a draft in the field.
        if let editing { composer.beginEdit(editing, chat: live?.values.chatID ?? "") }
        _composer = State(initialValue: composer)
    }

    private var chat: String { live?.values.chatID ?? "" }
    private var target: PhoneAttachmentTarget? { live?.actions.attachmentTarget }
    private var draftTarget: PhoneChatDrafts.Target? {
        guard let live, let target else { return nil }
        return savedDrafts?.target(live.values, files: target)
    }

    private func leaveEditor() {
        guard let visit = draftVisit else { return }
        draftVisit = nil
        let id = visit.files.route.chatID
        let hasFiles = !attachments.chips(for: visit.files).isEmpty
        let value = composer.ordinaryText(chat: id, hasFiles: hasFiles)
        if let value, savedDrafts?.handOff(visit, text: value) == true {
            // A surviving tab must restore the final words, not this partial copy.
            composer.edit("", chat: id)
            draftOrigins[id] = nil
            return
        }
        draftOrigins[id] = composer.text(of: id).isEmpty ? nil : visit.target
        savedDrafts?.leave(visit, text: value)
    }

    private func enterEditor(_ next: PhoneChatDrafts.Target?) {
        guard draftVisit?.target != next else { return }
        leaveEditor()
        guard let next, let target, let savedDrafts else { return }
        // The composer may itself have survived a tab switch. Never copy
        // its older words to a replacement chat with a reused identifier.
        if let origin = draftOrigins[chat], origin != next, !text.isEmpty { return }
        let visit = PhoneChatDrafts.Visit(target: next, files: target)
        draftVisit = visit
        if let saved = savedDrafts.open(visit) {
            composer.restore(saved, chat: chat, hasFiles: !attachments.chips(for: target).isEmpty)
        }
    }
    private var files: [BNAttachment]? { attachments.ready(for: target) }
    private var text: String { composer.text(of: chat) }
    private var empty: Bool { text.isEmpty }
    /// The draft of Chief in the field: Send sends it, with this text.
    private var editing: ChatComposer.DraftEdit? { composer.editingDraft(chat: chat) }
    private var canSend: Bool {
        if let editing {
            guard let live else { return !empty }
            // A draft goes whether the agent of this chat works or not: it is not a prompt of this chat's turn.
            return !ChatScreen.isWaiting(live.values) && composer.draftSend(chat: chat) != nil
                && ChatComposer.isFree(composer.stripState(editing.actionID))
        }
        guard let live else { return false }
        return !startingChat && composer.canSend(chat: chat, values: live.values, files: files)
    }
    private var factor: CGFloat { PhoneTheme.factor(setting) }

    /// Card A2803: the dictation of the app.
    private var dictation: Dictation? { live?.actions.dictation }

    /// Where the dictation of the chat on screen stands: idle when none runs
    /// for it (another chat may dictate).
    private var dictationPhase: DictationPhase {
        if let picture { return picture.phase }
        guard let dictation, dictation.key == chat else { return .idle }
        return dictation.phase
    }

    private var dictationFailure: String? {
        picture?.failure ?? composer.dictationFailure(chat: chat)
    }

    /// Why the mic is off, or nil. The pictures show it on.
    private var micOff: String? {
        live.flatMap { ChatScreen.micOff(values: $0.values, actions: $0.actions) }
    }

    /// The mic: the words go into the draft of the chat on screen.
    private func dictate() {
        _ = pressMic(nil, held: false)
    }

    private func pressMic(_ shown: PhoneHoldDictation.Target?, held: Bool) -> UUID? {
        guard let live, micOff == nil, !held || editorIsEmpty else { return nil }
        if let draftVisit, draftVisit.target != draftTarget { return nil }
        return hold.start(shown, current: { held ? holdVisit : nil }, live: live, composer: $composer,
                          held: held, drafts: savedDrafts, visit: draftVisit)
    }

    private var holdVisit: PhoneHoldDictation.Target? {
        guard let live, picture == nil, !voiceOver, enabled, phase == .active,
              holdDrawer == nil || !drawerVisible, let draftVisit, draftVisit.target == draftTarget else { return nil }
        let blocked = creating || startingChat || editing != nil || pickedModel != nil || pickedEffort != nil
            || slashSheet != nil || showingSettings
        return PhoneHoldDictation.Target(live, editor: draftVisit.id, model: holdHost(), blocked: blocked,
                                          hasFiles: !attachments.chips(for: target).isEmpty)
    }

    /// The field of the chat on screen: what is typed belongs to that chat.
    private var typed: Binding<String> {
        Binding(get: { composer.text(of: chat) }, set: { next in
            // A vertical field can deliver the software keyboard's Go as a newline.
            // A pasted command, edited argument or multiline prompt stays ordinary text.
            if let menu = slash, let first = menu.first, next == menu.text + "\n" {
                choose(first, in: menu)
            } else {
                composer.edit(next, chat: chat)
            }
        })
    }

    private var slash: PhoneSlashMenu? {
        guard text.first == "/", !slashDismissed, let live, dictationPhase == .idle, !startingChat,
              !composer.isSending(chat: chat), pickedModel == nil, pickedEffort == nil else { return nil }
        return PhoneSlashMenu(
            text: text, live: live, editing: editing != nil, hasFiles: !attachments.chips(for: target).isEmpty,
            canShip: shipRoute != nil, changes: changes?.id, choices: choices, choicesFailure: choicesFailure, creating: creating)
    }

    private func choose(_ command: PhoneSlashCommand, in menu: PhoneSlashMenu) {
        guard let live, let current = menu.destination(command, current: slash) else { return }
        if command == .changes, changes?.source() == nil { return }
        // The text belongs to this exact menu. Clear it before a route can
        // switch chats, and leave all writes to the destination's controls.
        composer.edit("", chat: current.route.chatID)
        focused = false
        switch command {
        case .terminal: live.actions.openTerminal()
        case .pr, .merge: shipRoute?(.ship(current.key))
        case .changes: slashSheet = PhoneSlashSheet(id: .changes, target: current)
        case .model: slashSheet = PhoneSlashSheet(id: .model, target: current)
        case .new: openChats()
        }
    }

    @ViewBuilder private func destination(_ sheet: PhoneSlashSheet) -> some View {
        if let live, live.actions.slashTarget(live.values) == sheet.target {
            switch sheet.id {
            case .changes:
                PhoneChangesSheet(entry: changes?.id == sheet.target.key ? changes : nil)
            case .model:
                if let choices {
                    PhoneSlashModels(choices: choices, values: live.values) { choice, model in
                        guard slashSheet?.target == sheet.target, live.actions.slashTarget(live.values) == sheet.target,
                              (model ? choices.models : choices.efforts).contains(choice) else { return }
                        slashSheet = nil
                        if model, choice.id != live.values.modelID { pick(model: choice.id, from: sheet.target) }
                        if !model, choice.id != live.values.effortID { pick(effort: choice.id, from: sheet.target) }
                    }
                }
            }
        } else {
            Text("This chat is no longer available.")
            Button("Done") { slashSheet = nil }
        }
    }

    // MARK: The strip (card A3011)

    /// A tap on a button of the strip (10.3 rules 2 and 3).
    private func tap(_ row: ChiefStripRow, _ button: ChiefStripButton) {
        switch button {
        case .open:
            live?.actions.openPlan(row.id)
        case .edit:
            composer.beginEdit(row, chat: chat)
            focused = true
        case .send where editing?.actionID == row.id:
            sendDraft()
        case .undo, .send, .drop:
            if let decision = button.decision { decide(row.id, decision, text: nil) }
        }
    }

    /// Send of the draft in the field, from the composer or from its row:
    /// with the field's text, and the field empties once the host took it.
    private func sendDraft() {
        guard let send = composer.draftSend(chat: chat) else { return }
        decide(send.actionID, .send, text: send.text, endsEdit: true)
    }

    /// One decision of a row: once, until the host answers (10.3 rule 3). A
    /// command of the host: it needs no stream of the chat, so it goes also
    /// while the chat catches up, and a hold is undone in time.
    private func decide(_ id: String, _ decision: BNChiefDecisionKind, text: String?, endsEdit: Bool = false) {
        guard let live, composer.beginDecision(id, decision) else { return }
        let chatID = chat
        let sentText = endsEdit ? composer.text(of: chatID) : nil
        Task {
            do {
                try await live.actions.decide(id, decision, text)
                composer.endDecision(id, decision, failure: nil)
                if let sentText { composer.finishEditSend(chat: chatID, sentText: sentText) }
            } catch {
                let ended = error as? ChiefActionFailed
                composer.endDecision(id, decision, failure: ended?.message ?? PhoneCreateError.of(error).message)
                // The action ran and failed: its row goes, and its edit with
                // it. The field keeps the owner's words, and says so.
                if let sentText, ended != nil {
                    composer.finish(chat: chatID, sent: sentText, delivered: false)
                }
            }
        }
    }

    private var allowsStarter: Bool {
        guard let live, !startingChat, dictationPhase == .idle, editing == nil else { return false }
        return PhoneChatStarter.canSend(live.values, route: target?.route, composer: composer, hasFiles: !attachments.chips(for: target).isEmpty)
    }

    private var editorIsEmpty: Bool {
        // A marked composition may not have reached the SwiftUI binding yet.
        #if os(iOS)
        func input(in view: UIView) -> (any UITextInput)? {
            if view.isFirstResponder { return view as? any UITextInput }
            for child in view.subviews {
                if let active = input(in: child) { return active }
            }
            return nil
        }
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes where scene.activationState == .foregroundActive {
            if let window = scene.keyWindow, let active = input(in: window) {
                return !active.hasText && active.markedTextRange == nil
            }
        }
        #endif
        return !focused
    }

    private func draft(_ choice: ChatDraftStarter) {
        guard let live else { return }
        let blocked = creating || startingChat || dictationPhase != .idle || pickedModel != nil || pickedEffort != nil
            || showingSettings || slashSheet != nil || !editorIsEmpty
        if composer.draftPrompt(choice, in: live, hasFiles: !attachments.chips(for: target).isEmpty, blocked: blocked) {
            focused = true
        }
    }

    private func submit(starter: PhoneChatStarter? = nil) {
        if editing != nil {
            sendDraft()
            return
        }
        guard let live, let files, let sent = composer.begin(chat: chat, values: live.values, files: files) else { return }
        let chatID = chat
        let ids = attachments.chips(for: target).map(\.id)
        Task {
            do {
                guard attachments.ready(for: live.actions.attachmentTarget) == files else {
                    composer.finish(chat: chatID, sent: sent, delivered: false)
                    return
                }
                let delivered: Bool
                if let starter {
                    delivered = try await starter.send(values: live.values, actions: live.actions)
                } else {
                    delivered = try await ChatScreen.send(sent, values: live.values, actions: live.actions, files: files)
                }
                if delivered { for id in ids { attachments.remove(id) } }
                composer.finish(chat: chatID, sent: sent, delivered: delivered)
            } catch {
                // A prompt with too many blocks needs an edit before another attempt.
                let refusal = files.isEmpty ? nil : (error as? CommandError)?.message
                composer.finish(chat: chatID, sent: sent, delivered: false, refusal: refusal)
            }
        }
    }

    var body: some View {
        let menu = slash
        VStack(spacing: 0) {
            if let live, PhoneChatStarter.shows(live.values) {
                PhoneNewChat(values: live.values, available: allowsStarter, draft: { draft($0) }) { choice in
                    guard allowsStarter, live.actions.canStartPrompt(choice) else { return }
                    composer.edit(choice.rawValue, chat: chat)
                    submit(starter: choice)
                }
                .frame(minHeight: 0, maxHeight: .infinity)
            }
            if !strip.isEmpty {
                ChiefStripView(
                    rows: strip, editing: editing?.actionID, states: composer.stripStates(strip),
                    now: { [stripClock, stripNow] in stripClock?.now() ?? stripNow() },
                    height: height, tap: { tap($0, $1) })
                    // The expiry task can keep the same row IDs across a new welcome.
                    .id(stripClock)
            }
            if let menu {
                PhoneSlashList(menu: menu, height: height, choose: { choose($0, in: menu) }, keepText: { slashDismissed = true })
                    .layoutPriority(1)
            }
            box(menu)
                .layoutPriority(menu == nil ? 0 : 1)
        }
        .preference(key: ChatPullBlocked.self, value: focused || slashSheet != nil || showingSettings || startingChat)
        .sheet(item: $slashSheet) { destination($0) }
        .onChange(of: text) { slashDismissed = false }
        .onChange(of: focused) {
            // iOS may consume Escape itself to resign the editing field.
            if !focused, menu != nil { slashDismissed = true }
        }
        // Stop may ask again when the state of the chat changes.
        .onChange(of: live?.values.running) { composer.stateChanged(chat: chat) }
        .onChange(of: live?.values.connected) { if live?.values.connected == true { composer.connected(chat: chat) } }
        .onChange(of: draftTarget, initial: true) { _, next in enterEditor(next) }
        // The host's efforts are those of the model the chat has now: asked again when it changes.
        .task(id: live.map { $0.values.chatID + "|" + $0.values.modelID }) { await loadChoices() }
        // A draft is bound to the chat where its edit began: another chat ends the edit, and the draft stays (10.3 rule 2).
        .onChange(of: chat) { old, _ in
            slashSheet = nil
            slashDismissed = false
            pickFailure = nil
            composer.endEdit(chat: old, clear: true)
            // Another chat on screen: done, and the words go to the chat of the tap.
            hold.finish(chat: old)
        }
        // A dictation that failed says why under the text of its chat.
        .onChange(of: dictation?.phase) { _, phase in
            if phase == .idle, let failure = dictation?.failure { composer.dictationFailed(chat: failure.key, failure.text) }
        }
        // The composer gone (the terminal over it, or the way back): done.
        .onDisappear {
            leaveEditor()
            hold.finish(chat: chat)
        }
        .onChange(of: strip.map(\.id)) { _, ids in composer.stripChanged(Set(ids)) }
        .sheet(isPresented: $showingSettings) {
            let source = choices?.source
            PhoneChatSettings(choices: choices?.newChatModels ?? [], selected: $preferredModel,
                              save: { live?.actions.saveDefaultModel($0) }, done: { showingSettings = false },
                              effort: live?.actions.defaultEffort() ?? "",
                              efforts: { model in
                                  guard let source else { return [] }
                                  return live?.actions.effortChoices(model, source) ?? []
                              }, saveEffort: { value, model in
                                  guard let source else { return }
                                  live?.actions.saveDefaultEffort(value, model, source)
                              })
        }
    }

    /// Part 30. "Draft → Bastion / tokyo / Billing page" over the field while
    /// a draft of Chief is in it, and the cross that ends the edit.
    @ViewBuilder private var editLine: some View {
        if let editing {
            let place = strip.first { $0.id == editing.actionID }
            // The slot asks the line for its height at the width of the box: a line that wraps never asks for a column of letters.
            HostRowSlot {
                editLineRow(place)
            }
            .padding(.horizontal, Z.textSide)
            .padding(.top, S.editTop)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(ChiefPhoneID.editing)
        }
    }

    private func editLineRow(_ place: ChiefStripRow?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: S.editGap) {
            Image(systemName: "square.and.pencil")
                .phoneFont(S.editIcon, .semibold)
                .foregroundStyle(C.orange)
                .accessibilityHidden(true)
            Text(place.map { "Editing: " + $0.shortPlace } ?? "Editing Chief's draft")
                .phoneFont(S.editSize, .medium)
                .foregroundStyle(C.soft)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button { composer.endEdit(chat: chat, clear: true) } label: {
                Image(systemName: "xmark")
                    .phoneFont(S.editClose, .bold)
                    .foregroundStyle(C.mute)
                    .tapTarget(width: S.editClose, height: S.editClose)
            }
            .buttonStyle(PhonePlainStyle())
            .accessibilityLabel("Stop editing the draft")
            .accessibilityIdentifier(ChiefPhoneID.stopEditing)
        }
    }

    private func box(_ menu: PhoneSlashMenu?) -> some View {
        VStack(spacing: 0) {
            editLine
            if editing == nil, let target, !attachments.chips(for: target).isEmpty {
                PhoneAttachmentChips(files: attachments, target: target)
                    .disabled(composer.isSending(chat: chat))
                if let problem = attachments.capacityProblem(adding: 0, to: target, text: text) {
                    Text(verbatim: problem)
                        .phoneFont(A.detailSize)
                        .foregroundStyle(C.del)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, Z.textSide)
                        .accessibilityIdentifier("composer.attachment.limit")
                        .onAppear { AccessibilityNotification.Announcement(problem).post() }
                }
            }
            field(menu)
                .padding(.horizontal, Z.textSide)
                .padding(.top, editing == nil ? Z.textTop : S.editGap)
            if composer.showsError(chat: chat) {
                Text(verbatim: composer.refusal(chat: chat) ?? ChatScreen.sendFailedLine(host: live?.values.workspace.machine.name ?? ""))
                    .phoneFont(A.detailSize)
                    .foregroundStyle(C.del)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Z.textSide)
                    .padding(.top, A.detailTop)
                    .accessibilityIdentifier("composer.error")
            }
            if let dictationFailure {
                Text(dictationFailure)
                    .phoneFont(A.detailSize)
                    .foregroundStyle(C.del)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Z.textSide)
                    .padding(.top, A.detailTop)
                    .accessibilityIdentifier("composer.dictateError")
            }
            if composer.showsStopError(chat: chat) {
                Text(ChatScreen.stopFailedLine(host: live?.values.workspace.machine.name ?? ""))
                    .phoneFont(A.detailSize)
                    .foregroundStyle(C.del)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Z.textSide)
                    .padding(.top, A.detailTop)
                    .accessibilityIdentifier("composer.stopError")
            }
            if let pickFailure {
                Text(pickFailure)
                    .phoneFont(A.detailSize)
                    .foregroundStyle(C.del)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Z.textSide)
                    .padding(.top, A.detailTop)
                    .accessibilityIdentifier("composer.pickError")
            }
            controls(menu)
        }
        .background(RoundedRectangle(cornerRadius: Z.radius, style: .continuous).fill(C.surface))
        .overlay(RoundedRectangle(cornerRadius: Z.radius, style: .continuous).strokeBorder(C.lineStrong, lineWidth: PhoneTheme.Metric.hairline))
        .padding(.horizontal, Z.side)
        .padding(.bottom, Z.bottom)
    }

    private func loadChoices() async {
        guard let live else { return }
        let requestedChat = live.values.chatID
        loadedChoices = nil
        loadFailure = nil
        do {
            let loaded = try await live.actions.choices(requestedChat)
            guard !Task.isCancelled, chat == requestedChat else { return }
            loadedChoices = loaded
        } catch {
            // Another chat, or the screen went: the command was dropped, no failure to show.
            if Task.isCancelled { return }
            loadFailure = PhoneCreateError.of(error).message
        }
    }

    private func startChat(_ choice: NewChatModel) {
        guard let live, !startingChat else { return }
        let source = choices?.source
        startingChat = true
        pickFailure = nil
        Task {
            do {
                if let source, !live.actions.choicesCurrent(source) { throw PhoneCreateError.notConnected }
                try await live.actions.startModelChat(choice)
            }
            catch { pickFailure = ChatScreen.newChatFailedLine(PhoneCreateError.of(error).message) }
            startingChat = false
        }
    }

    /// A pick of a menu: `update_chat`; the menu shows the pick until then.
    private func pick(model: String? = nil, effort: String? = nil, from slash: PhoneSlashTarget? = nil) {
        guard let live else { return }
        let source = choices?.source
        let chatID = live.values.chatID
        if let model { pickedModel = model }
        if let effort { pickedEffort = effort }
        pickFailure = nil
        Task {
            do {
                if let slash, live.actions.slashTarget(live.values) != slash { throw PhoneCreateError.notConnected }
                if let source, !live.actions.choicesCurrent(source) { throw PhoneCreateError.notConnected }
                try await live.actions.pick(chatID, model, effort)
            } catch {
                pickFailure = ChatScreen.pickFailedLine(model: model != nil, PhoneCreateError.of(error).message)
            }
            if model != nil { pickedModel = nil }
            if effort != nil { pickedEffort = nil }
        }
    }

    /// Resolve both a pending pick and the current ID through the agent's names.
    private func shown(_ picked: String?, in list: [PhoneChoice]?, else current: String) -> String {
        guard let picked else { return current }
        return list?.first { $0.id == picked }?.name ?? current
    }

    private func field(_ menu: PhoneSlashMenu?) -> some View {
        // The visibility key defaults to true outside the shell, which supplies the hold action.
        let covered = holdDrawer != nil && drawerVisible
        let spacing = PhoneTheme.lineSpacing(Z.textLine, size: Z.textSize, factor: factor)
        let offersCommands = live?.values.recordID != nil && live?.values.thread == false && editing == nil
            && attachments.chips(for: target).isEmpty
        let prompt = offersCommands ? "Reply, or type / for commands" : "Ask for a change"
        return ZStack(alignment: .topLeading) {
            if empty {
                // Card A318: while the agent works, a message steers it. Part 28: the mic listens.
                Text(
                    dictationPhase == .starting || dictationPhase == .listening
                        ? "Listening…" : live?.values.running == true && live?.values.steers == true ? "Steer the agent" : prompt)
                    .phoneFont(Z.textSize)
                    .foregroundStyle(C.placeholder)
                    .accessibilityHidden(true)
            }
            Group {
                // Remove the responder as search appears. Otherwise iOS can restore
                // it under a sheet opened from the drawer.
                if covered {
                    Text(verbatim: text)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityHidden(true)
                } else {
                    TextField("", text: typed, axis: .vertical)
                        .textFieldStyle(.plain)
                        .focused($focused)
                        .submitLabel(menu?.first == nil ? .return : .go)
                        .onSubmit {
                            if let menu, let first = menu.first { choose(first, in: menu) }
                        }
                        .onKeyPress(keys: [.return, .escape], phases: .down) { key in
                            guard let menu else { return .ignored }
                            return menu.handle(key.key, modifiers: key.modifiers, keepText: { slashDismissed = true }) {
                                choose($0, in: menu)
                            }
                        }
                        .accessibilityLabel("Ask for a change")
                        .accessibilityHint(offersCommands ? "Type slash for commands" : "")
                        .accessibilityIdentifier("composer.text")
                }
            }
            .phoneFont(Z.textSize, mono: menu != nil)
            .foregroundStyle(C.text)
            .tint(C.text)
            .lineLimit(1...Z.maxLines)
        }
        .onChange(of: covered) { if covered && focused { focused = false } }
        .onChange(of: focusRequests) { if !covered { focused = true } }
        .lineSpacing(spacing)
        // Half of the extra space above and under, so a line is as high as
        // `textLine` and the first one sits as in the design.
        .padding(.vertical, spacing / 2)
    }

    /// The menus, attach, the mic and Send; while the mic of this chat
    /// dictates, the row of the dictation.
    private func controls(_ menu: PhoneSlashMenu?) -> some View {
        ZStack {
            if dictationPhase != .idle {
                DictationBar(
                    phase: dictationPhase, level: { [dictation] in dictation?.level ?? 0 }, startedAt: dictation?.startedAt,
                    picture: picture, feedback: hold.feedback,
                    cancel: { [dictation] in dictation?.cancel() }, done: { [dictation] in dictation?.finish() }
                )
                .padding(.horizontal, Z.rowSide)
                .frame(minHeight: Z.rowHeight)
            } else {
                row(menu)
            }
        }
        #if os(iOS)
        .overlay(alignment: .trailing) {
            if let live, !voiceOver, enabled, phase == .active, picture == nil,
               hold.target != nil || micOff == nil {
                // Even an ineligible long press must win over the tap recognizer.
                let shown = hold.target != nil || hold.available(live, composer: composer) ? holdVisit : nil
                if hold.target == nil || hold.target == shown {
                    PhoneHoldMic(hold: hold) { held in
                        pressMic(held ? shown : nil, held: held)
                    }
                    .id(shown)
                    .id(draftVisit?.id)
                    .id(chat)
                    .frame(width: PhoneTheme.Metric.tap, height: Z.rowHeight)
                    .padding(.trailing, Z.rowSide + Z.send * factor)
                    .accessibilityHidden(true)
                }
            }
        }
        #endif
    }

    private func row(_ commands: PhoneSlashMenu?) -> some View {
        let send = Z.send * factor
        return HStack(spacing: 0) {
            menu(
                shown(pickedModel ?? live?.values.modelID, in: choices?.models, else: model), name: "Model", weight: .medium, color: C.text,
                list: choices?.models, selected: pickedModel ?? live?.values.modelID ?? ""
            ) { pick(model: $0) }
            // The effort gives way first when the row is too narrow.
            menu(
                shown(pickedEffort ?? live?.values.effortID, in: choices?.efforts, else: effort), name: "Effort", weight: .regular, color: C.soft, shrinks: true,
                list: choices?.efforts, selected: pickedEffort ?? live?.values.effortID ?? ""
            ) { pick(effort: $0) }
            .layoutPriority(-1)
            if let target, let live {
                PhoneAttachmentButton(
                    files: attachments, target: target, draft: { composer.text(of: target.route.chatID) },
                    openTerminal: live.values.thread ? nil : live.actions.openTerminal,
                    changes: changes)
                    .id(target.route)
                    .disabled(editing != nil || composer.isSending(chat: chat) || ChatScreen.isWaiting(live.values))
            } else {
                Image(systemName: "paperclip")
                    .phoneFont(Z.attachIcon)
                    .foregroundStyle(C.mute)
                    .frame(minWidth: PhoneTheme.Metric.tap, minHeight: Z.rowHeight)
                    .accessibilityLabel("Attach")
            }
            Spacer(minLength: 0)
            micButton
            // A draft of Chief in the field goes with Send, also while this chat's agent works.
            if let live, editing == nil, ChatScreen.showsStop(text, values: live.values, hasFiles: files?.isEmpty == false) {
                stopButton(send)
            } else {
                sendButton(send, menu: commands)
            }
        }
        .padding(.horizontal, Z.rowSide)
        .frame(minHeight: Z.rowHeight)
    }

    /// Card A2803: the mic, as the attach button, just before Send.
    private var micButton: some View {
        let off = micOff
        return Button(action: dictate) {
            Image(systemName: "mic")
                .phoneFont(Z.attachIcon)
                .foregroundStyle(C.mute)
                .frame(minWidth: PhoneTheme.Metric.tap, minHeight: Z.rowHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(PhonePlainStyle())
        .disabled(off != nil)
        .opacity(off == nil ? 1 : PhoneTheme.Talks.dimmed)
        .accessibilityLabel("Dictate")
        .accessibilityHint(off ?? "Speak, and your words go into the text")
        .accessibilityIdentifier("composer.dictate")
    }

    private func sendButton(_ side: CGFloat, menu: PhoneSlashMenu?) -> some View {
        let on = menu == nil ? (live == nil ? !empty : canSend) : menu?.first != nil
        return Button {
            if let menu {
                if let first = menu.first { choose(first, in: menu) }
            } else {
                submit()
            }
        } label: {
            Image(systemName: menu == nil ? "arrow.up" : "return")
                .phoneFont(Z.sendIcon, .semibold)
                .foregroundStyle(on ? C.bg : C.mute)
                .frame(width: side, height: side)
                .background(Circle().fill(on ? C.text : C.raised))
                .tapTarget(width: side, height: side)
        }
        .buttonStyle(PhonePlainStyle())
        .disabled(live != nil && !on)
        .accessibilityLabel(menu.map { "Open " + ($0.first?.word ?? "command") } ?? (editing == nil ? "Send" : "Send the draft"))
        .accessibilityIdentifier("composer.send")
    }

    /// In place of Send while the agent works: one interrupt.
    private func stopButton(_ side: CGFloat) -> some View {
        let asked = composer.stopWasAsked(chat: chat)
        return Button {
            if let live { composer.stop(chat: chat, values: live.values, actions: live.actions) }
        } label: {
            Image(systemName: "stop.fill")
                .phoneFont(Z.sendIcon, .semibold)
                .foregroundStyle(C.bg)
                .frame(width: side, height: side)
                .background(Circle().fill(C.text))
                .tapTarget(width: side, height: side)
        }
        .buttonStyle(PhonePlainStyle())
        .disabled(asked)
        .opacity(asked ? PhoneTheme.Metric.pressed : 1)
        .accessibilityLabel("Stop")
        .accessibilityIdentifier("composer.stop")
    }

    /// A menu of the composer: the list of the host with a check mark on
    /// `selected`; "Loading…" until the list comes; the reason and "Try
    /// again" when it does not. With no list (the sample, or an agent that
    /// offers no choice) it only shows.
    @ViewBuilder
    private func menu(
        _ title: String, name: String, weight: Font.Weight, color: Color, shrinks: Bool = false, list: [PhoneChoice]?, selected: String,
        pick: @escaping (String) -> Void
    ) -> some View {
        if live == nil || (list?.isEmpty == true && name != "Model") {
            menuLabel(title, weight: weight, color: color, shrinks: shrinks)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: name + ", " + title))
        } else {
            Menu {
                if let list, name == "Model", !list.isEmpty {
                    let agent = choices?.currentAgentName ?? ""
                    Section(agent.isEmpty ? "Model" : agent) {
                        ForEach(list) { row in
                            modelButton(row.name, note: row.note, selected: row.id == selected) {
                                guard row.id != selected, choices?.models.contains(row) == true else { return }
                                pick(row.id)
                            }
                        }
                    }
                } else if let list {
                    Picker(name, selection: Binding(get: { selected }, set: { if $0 != selected { pick($0) } })) {
                        ForEach(list) { Text($0.name).tag($0.id) }
                    }
                    .pickerStyle(.inline)
                } else if let choicesFailure {
                    Text("The list did not come: \(choicesFailure).")
                    Button("Try again") { Task { await loadChoices() } }
                } else {
                    Text("Loading…")
                }
                if name == "Model", let choices {
                    // Another agent's model starts a fresh chat; this chat keeps its agent.
                    ForEach(NewChatModel.byAgent(choices.newChatModels.filter { $0.agent != choices.currentAgent }), id: \.first?.agent) { group in
                        Section("New \(group.first?.agentName ?? "") chat") {
                            ForEach(group) { choice in
                                modelButton(choice.name, note: choices.note(for: choice)) {
                                    guard self.choices?.newChatModels.contains(choice) == true else { return }
                                    startChat(choice)
                                }
                                    .disabled(startingChat || live.map { ChatScreen.isWaiting($0.values) } == true)
                                    .accessibilityIdentifier("composer.newChat.\(choice.id)")
                            }
                        }
                    }
                    ForEach(choices.notices, id: \.self) { Text($0) }
                    if !choices.notices.isEmpty { Button("Try again") { Task { await loadChoices() } } }
                    Section {
                        Button {
                            preferredModel = live?.actions.defaultModel()
                            showingSettings = true
                        } label: {
                            Label("Default model…", systemImage: "slider.horizontal.3")
                        }
                        .accessibilityIdentifier("composer.defaultModel")
                    }
                }
            } label: {
                menuLabel(title, weight: weight, color: color, shrinks: shrinks)
            }
            .menuIndicator(.hidden)
            .menuOrder(.fixed)
            .accessibilityLabel(Text(verbatim: name + ", " + title))
            .accessibilityIdentifier("composer.\(name.lowercased())")
        }
    }

    private func modelButton(_ name: String, note: String, selected: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(verbatim: name)
            if !note.isEmpty { Text(verbatim: note) }
            if selected { Image(systemName: "checkmark") }
        }
        .accessibilityLabel(Text(verbatim: name))
        .accessibilityValue(Text(verbatim: note))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func menuLabel(_ title: String, weight: Font.Weight, color: Color, shrinks: Bool) -> some View {
        HStack(spacing: Z.arrowGap) {
            Text(title)
                .phoneFont(Z.pillSize, weight)
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(shrinks ? Z.effortMinScale : 1)
            Image(systemName: "chevron.down")
                .phoneFont(Z.arrow, .semibold)
                .foregroundStyle(C.mute)
        }
        .padding(.horizontal, Z.pillSide)
        .frame(minHeight: Z.rowHeight)
        .contentShape(Rectangle())
    }
}
