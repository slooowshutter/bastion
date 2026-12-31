import AppKit
import BastionKit
import Combine
import SwiftUI

// Part 30, card A3001 (CONTRACTS-30.md 10.2). Chief's place in a dock window:
// Chief's workspace in front of the workspace that the owner picked, shown as
// a workspace is shown. Its threads are the chat tabs, "+" is a new thread,
// and the title bar says "Chief" with its mark and the name of the host. No
// second chat stack: the window's own chats, dock and title bar show it
// (`WorkController.showChief`, `DockRootView.chiefHost`).
//
// The Sidebar's row "Chief" and the command bar ask for it (`ChiefActions`).
// A host with no home yet gets `open_chief`, a home with no thread gets a
// first thread (`create_chat`), each sent once: a second click while the
// answer is on its way sends nothing. Until Chief's workspace and a thread
// are on the host's lists, and when something fails, a notice stands where
// the workspace goes (`ChiefStage`): the host's own words with Retry, one
// sentence for a window with no host or a host older than part 30. Home and
// the place share their room: one goes when the other comes, and a workspace
// that the owner picks takes the place of Chief's.

/// The accessibility IDs of Chief's place and of Chief in the Sidebar.
enum ChiefID {
    /// The Sidebar's row "Chief", its mark and its count.
    static let row = "sidebar.chief"
    static let rowGlyph = "sidebar.chief.mark"
    static let rowCount = "sidebar.chief.count"
    /// Chief's mark at the end of a workspace's row (10.2 rule 4).
    static func rowMark(_ workspaceID: String) -> String { "sidebar.rowChief.\(workspaceID)" }
    /// The notice where the workspace goes, its sentence, the host's words and Retry.
    static let place = "chief.place"
    static let placeText = "chief.place.text"
    static let placeDetail = "chief.place.detail"
    static let retry = "chief.place.retry"
}

/// The ID that card A3000's tests find the place by.
enum ChiefPlaceID {
    static let stage = ChiefID.place
}

/// The words of Chief's place.
enum ChiefText {
    static let title = "Chief"
    /// The command bar's two commands (10.2 rule 1).
    static let newThread = "Chief: New thread"
    static let rowTip = "Chief's threads"
    static let retry = "Retry"
    static func opening(_ host: String) -> String { "Opening Chief on \(host)…" }
    static func firstThread(_ host: String) -> String { "Starting a thread of Chief on \(host)…" }
    static func notOpened(_ host: String) -> String { "Chief did not open on \(host)" }
    static func noThread(_ host: String) -> String { "No thread was made on \(host)" }
    /// 10.2 rule 5, in one sentence each.
    static let noHost = "Chief runs on a Mac with Bastion, and this window has none yet."
    static func outdated(_ host: String) -> String { "\(host) runs a Bastion from before Chief: update Bastion there to use Chief." }
}

/// The sizes of Chief's mark where this card draws it.
enum ChiefMetrics {
    /// In the Sidebar's row, in the box of a glyph (`SidebarMetrics.iconBox`).
    static let rowGlyph: CGFloat = 14
    /// At the end of a workspace's row, and the room before it.
    static let rowMark: CGFloat = 12
    static let rowMarkGap: CGFloat = 8
    /// In the title bar, before "Chief" (as Home's house, `HomeMetrics.glyph`).
    static let titleMark: CGFloat = 14
    /// In the notice of the place.
    static let noticeMark: CGFloat = 28
    static let noticeWidth: CGFloat = 520
}

/// What the window tells its views about Chief's place.
enum ChiefEvents {
    /// Posted after the place turns on or off, with the `NSWindow` as its object and `userInfo[onKey]` a `Bool`. The
    /// Sidebar lights its row "Chief" and draws the selected workspace lighter while it is on.
    static let didChange = Notification.Name("bastion.chief.didChange")
    static let onKey = "on"
}

/// Chief's place in a dock window. `DockWindowController` keeps one and answers `ChiefActions.showChief` with it.
@MainActor
final class ChiefPlace {
    /// A command of the place.
    enum Step: Equatable {
        /// `open_chief`.
        case open
        /// `create_chat` in Chief's workspace: the first thread, or a new one.
        case thread
    }

    /// Where the place is.
    enum Phase: Equatable {
        case off
        /// The window knows no host.
        case noHost
        /// A command is on its way, or its answer waits for the host's lists.
        case opening(hostID: String, step: Step)
        /// A command failed: the host's words, and the step that Retry sends again.
        case failed(hostID: String, words: String, step: Step)
        /// The host is older than part 30.
        case outdated(hostID: String)
        /// Chief's workspace is in front.
        case shown(hostID: String, workspaceID: String)

        var hostID: String? {
            switch self {
            case .off, .noHost: nil
            case .opening(let hostID, _), .failed(let hostID, _, _), .outdated(let hostID), .shown(let hostID, _): hostID
            }
        }
    }

    private weak var owner: DockWindowController?
    private let style: StyleModel
    private(set) var phase = Phase.off {
        didSet { if phase != oldValue { phaseChanged(from: oldValue) } }
    }
    /// The command on its way to each host, if one is: nothing more is sent to that host until it is answered.
    private var asking: [String: Step] = [:]
    /// "Chief: New thread", or Retry of a thread: a thread is made once the place is in front.
    private var wantsThread = false
    /// The agent of that thread, as "+" picked it; `nil` takes the host's default.
    private var threadAgent: String?
    /// For each host, a thread that it made and its lists do not hold yet: none is asked for again there.
    private var made: [String: BNChat] = [:]
    /// True while Chief's workspace is in front of the work.
    private var inFront = false
    /// True while Chief's workspace waits behind Home, which came over the place (`home(on:)`).
    private var behindHome = false
    private var stage: ChiefStage?
    private var watch: AnyCancellable?
    /// The tabs of the workspace in front that Chief's has not (CONTRACTS-30.md 10.2 rule 2: no files, changes,
    /// checks or terminal), set aside while the place is in front and given back when it goes.
    private var drawers: [DockPanel] = []
    /// The "+" of the dock before the place: while it is in front, "+" makes a thread.
    private var plusBefore: DockPlusSource?
    /// The fixture's Chief, made once the fixture's window shows the place (`ChiefPlaceFixture`); none in the app.
    private var fixtureMade: ChiefPlaceFixture?
    nonisolated(unsafe) private var homeWatch: (any NSObjectProtocol)?

    /// How a command reaches a host: the window's (`sendChief`), and in the fixture its Chief's sample with the threads
    /// that the place makes. A test gives its own.
    var send: (_ hostID: String, _ command: BNCommand.OneOf_Body, _ done: @escaping @MainActor (DashboardCommands.Answer) -> Void) -> Void = { _, _, done in
        done(.failure(DashboardCommandFailure("no window")))
    }

    /// True while the place shows: Chief's workspace, or its notice.
    var isOn: Bool { phase != .off }

    init(owner: DockWindowController, style: StyleModel) {
        self.owner = owner
        self.style = style
        send = { [weak self, weak owner] hostID, command, done in
            if let answer = self?.fixture?.answer(command, onHost: hostID) { return done(answer) }
            guard let owner else { return done(.failure(DashboardCommandFailure("no window"))) }
            owner.sendChief(command, toHost: hostID, done: done)
        }
        // Home and the place share their room: Home coming by any way (the house, ⇧⌘H, the command bar) ends the place.
        homeWatch = NotificationCenter.default.addObserver(forName: HomeEvents.didChange, object: nil, queue: nil) { [weak self] note in
            guard let on = note.userInfo?[HomeEvents.onKey] as? Bool else { return }
            let window = ObjectIdentifier(note.object as AnyObject)
            MainActor.assumeIsolated {
                guard let self, let own = self.owner?.window, ObjectIdentifier(own) == window else { return }
                self.home(on: on)
            }
        }
    }

    deinit {
        if let homeWatch { NotificationCenter.default.removeObserver(homeWatch) }
    }

    /// The fixture's Chief, in a fixture's window whose Chief's sample is on.
    private var fixture: ChiefPlaceFixture? {
        if let fixtureMade { return fixtureMade }
        guard let owner, let made = ChiefPlaceFixture(window: owner) else { return nil }
        fixtureMade = made
        return made
    }

    // MARK: What the owner does

    /// The row "Chief" and the command bar: the place shows, or comes forward. Home goes first: the two share their
    /// room. Nothing while a sheet covers the window. While a command is on its way, a click sends nothing more; after
    /// a failure, it tries again.
    func show() {
        guard let owner, !owner.root.hasSheet else { return }
        if owner.palette.isOpen { owner.palette.close() }
        // Chief's workspace waits behind Home: it stays in front as Home goes.
        behindHome = false
        owner.home.leave()
        if case .opening(let hostID, _) = phase, hostID == owner.work?.currentHostID { return }
        if case .shown(let hostID, _) = phase, hostID == owner.work?.currentHostID, owner.work?.chiefWorkspace != nil {
            // A thread asked for (a notification, "Next Unread") comes in front.
            owner.chat?.changed()
            owner.chat?.focusComposer()
            return
        }
        begin()
    }

    /// "Chief: New thread", and "+" while the place is in front: a new thread, in front. The place shows first.
    func newThread(agent: String? = nil) {
        wantsThread = true
        threadAgent = agent
        if case .shown(let hostID, let workspaceID) = phase, owner?.work?.chiefWorkspace != nil {
            makeThread(onHost: hostID, workspaceID: workspaceID)
        } else {
            show()
        }
    }

    /// Retry of the notice: the step that failed goes again.
    func retry() {
        guard case .failed(_, _, let step) = phase else { return }
        if step == .thread { wantsThread = true }
        begin()
    }

    /// Home came while Chief's workspace was in front: the place is off at once, and the workspace that the owner
    /// picked comes back when Home goes. Brought back now, its chat would take the keyboard from Home, which would go.
    private func home(on: Bool) {
        if on, isOn {
            behindHome = inFront
            phase = .off
        } else if !on, behindHome {
            behindHome = false
            inFront = false
            giveBack()
            owner?.work?.leaveChief()
            fixtureMade?.leave()
        }
    }

    /// Leaves the place, if it shows: the workspace that the owner picked is there again. A command on its way is
    /// not taken back: its home or its thread waits for the next visit.
    func leave() {
        guard isOn else { return }
        let wasInFront = inFront
        inFront = false
        phase = .off
        guard wasInFront else { return }
        giveBack()
        owner?.work?.leaveChief()
        fixtureMade?.leave()
    }

    /// After each placing of the dock's groups: the notice follows the Sidebar.
    func placed() {
        stage?.place()
    }

    // MARK: The steps

    /// From what the host of the list holds now: the next step, or Chief's workspace in front.
    private func begin() {
        guard let work = owner?.work, let hostID = work.currentHostID, work.work(ofHost: hostID) != nil else {
            phase = .noHost
            return
        }
        advance(onHost: hostID)
    }

    /// `home`: the answer of `open_chief`, when the host's lists may not hold it yet.
    private func advance(onHost hostID: String, home given: BNChiefHome? = nil) {
        guard let work = owner?.work, let state = work.work(ofHost: hostID) else {
            phase = .noHost
            return
        }
        if let step = asking[hostID] {
            // Its answer comes once; this visit waits for it.
            phase = .opening(hostID: hostID, step: step)
            return
        }
        guard let home = state.chief.home ?? given else { return ask(.open, onHost: hostID) }
        let threads = owner?.chat?.chats(ofWorkspace: home.workspaceID, onHost: hostID) ?? state.chats(ofWorkspace: home.workspaceID)
        if made[hostID].map({ made in threads.contains { $0.chatID == made.chatID } }) == true { made[hostID] = nil }
        let listed = state.workspaces.contains { $0.workspaceID == home.workspaceID }
        if listed, !threads.isEmpty {
            enter(onHost: hostID, workspaceID: home.workspaceID)
        } else if threads.isEmpty, made[hostID] == nil {
            ask(.thread, onHost: hostID, workspaceID: home.workspaceID)
        } else {
            // The host made them; its lists bring them in a moment.
            phase = .opening(hostID: hostID, step: made[hostID] == nil ? .open : .thread)
            waitForLists()
        }
    }

    /// Sends one command; the place says that it waits.
    private func ask(_ step: Step, onHost hostID: String, workspaceID: String = "") {
        asking[hostID] = step
        phase = .opening(hostID: hostID, step: step)
        let command: BNCommand.OneOf_Body = step == .open ? .openChief(BNOpenChief()) : threadCommand(workspaceID: workspaceID, onHost: hostID)
        send(hostID, command) { [weak self] answer in self?.answered(step, onHost: hostID, workspaceID: workspaceID, answer) }
    }

    private func answered(_ step: Step, onHost hostID: String, workspaceID: String, _ answer: DashboardCommands.Answer) {
        asking[hostID] = nil
        if step == .thread {
            wantsThread = false
            threadAgent = nil
        }
        var home: BNChiefHome?
        switch answer {
        case .success(.chief(let answered)):
            home = answered
        case .success(.chat(let chat)):
            made[hostID] = chat
            home = BNChiefHome.with { $0.workspaceID = chat.workspaceID }
            owner?.chat?.show(chat.chatID, inWorkspace: chat.workspaceID)
            fixtureMade?.threadsChanged()
        case .success:
            return failed(step, onHost: hostID, words: DashboardCommandFailure.unexpected.text)
        case .failure(let failure):
            return failed(step, onHost: hostID, words: failure.text)
        }
        // The owner left while it was on its way: what the host made waits for the next visit.
        guard phase.hostID == hostID else { return }
        if case .shown = phase, inFront {
            owner?.chat?.focusComposer()
            return
        }
        advance(onHost: hostID, home: home)
    }

    private func failed(_ step: Step, onHost hostID: String, words: String) {
        guard phase.hostID == hostID else { return }
        if step == .open, FilesPageFacts.isOutdated(words) {
            phase = .outdated(hostID: hostID)
        } else {
            phase = .failed(hostID: hostID, words: PairSheetModel.shown(words), step: step)
        }
    }

    /// A new thread while the place is in front: no notice while it is on its way, the host's words if it fails.
    private func makeThread(onHost hostID: String, workspaceID: String) {
        guard asking[hostID] == nil else { return }
        asking[hostID] = .thread
        send(hostID, threadCommand(workspaceID: workspaceID, onHost: hostID)) { [weak self] answer in
            self?.answered(.thread, onHost: hostID, workspaceID: workspaceID, answer)
        }
    }

    /// `create_chat` of a thread: the agent that "+" picked, else the one a new chat takes when Chief runs on it,
    /// else Claude Code (4.3: Claude Code, Codex or OpenCode), with the model and the effort of a new chat.
    private func threadCommand(workspaceID: String, onHost hostID: String) -> BNCommand.OneOf_Body {
        var create = BNCreateChat()
        create.workspaceID = workspaceID
        create.agent = threadAgent ?? defaultAgent(workspaceID: workspaceID, onHost: hostID)
        if let chat = owner?.chat, !create.agent.isEmpty {
            let choices = chat.newChatChoices(agent: create.agent, onHost: hostID)
            create.model = choices.model
            create.effort = choices.effort
        }
        return .createChat(create)
    }

    /// The agent of a thread that names none. "": a host with no registry, whose only agent is Claude Code.
    private func defaultAgent(workspaceID: String, onHost hostID: String) -> String {
        guard let chat = owner?.chat else { return "" }
        let agents = chat.agents(onHost: hostID).filter(Self.runsChief)
        guard !agents.isEmpty else { return "" }
        let chosen = chat.agentForNewChat(inWorkspace: workspaceID, onHost: hostID, chosen: nil)
        if agents.contains(where: { $0.agentID == chosen }) { return chosen }
        return (agents.first { $0.kind == .claude } ?? agents[0]).agentID
    }

    /// True for an agent that a thread can run on (CONTRACTS-30.md 4.3): Claude Code, Codex or OpenCode.
    static func runsChief(_ agent: BNAgent) -> Bool {
        switch agent.kind {
        case .claude, .codex: true
        case .acp: agent.flavor == "opencode"
        default: false
        }
    }

    /// Chief's workspace and a thread are on the host's lists: they come in front.
    private func enter(onHost hostID: String, workspaceID: String) {
        guard let owner, let work = owner.work else { return }
        watch = nil
        let wasInFront = inFront
        phase = .shown(hostID: hostID, workspaceID: workspaceID)
        inFront = true
        if !wasInFront { setAside() }
        work.chiefReplaced = { [weak self] in self?.replaced() }
        work.showChief(workspaceID: workspaceID, onHost: hostID)
        fixture?.enter()
        owner.root.layoutSubtreeIfNeeded()
        owner.chat?.focusComposer()
        if wantsThread { makeThread(onHost: hostID, workspaceID: workspaceID) }
    }

    /// A workspace that the owner picked, or another host, took the place of Chief's: the place goes, and the work
    /// draws what was picked.
    private func replaced() {
        guard isOn || inFront else { return }
        behindHome = false
        let wasInFront = inFront
        inFront = false
        phase = .off
        guard wasInFront else { return }
        giveBack()
        fixtureMade?.leave()
    }

    // MARK: The dock while the place is in front

    /// Chief's workspace has no drawer: the tabs of files, changes, checks, search and the terminals are set aside, so
    /// that neither its layout nor the "+" has them, and "+" makes a thread. In the app, `DockAppHost` takes the
    /// terminals of the workspace away itself, and closing one's tab would stop it: they are left to it.
    private func setAside() {
        guard let owner else { return }
        let app = !(owner.chat?.shell is DockChatHost)
        let kept: Set<String> = [DockWorkShell.panelID, DashboardController.panelID, GetStartedController.panelID]
        drawers = owner.dock.panels.filter { panel in
            !kept.contains(panel.id) && !panel.id.hasPrefix("chat:") && !(app && panel.id.hasPrefix("term:"))
        }
        for panel in drawers { owner.dock.forget(panel.id) }
        plusBefore = owner.dock.plusSource
        owner.dock.plusSource = DockPlusSource(
            agents: { [weak self] in self?.plusAgents() },
            newChat: { [weak self] agent in self?.newThread(agent: agent) },
            machines: { nil },
            newTerminal: { _ in })
    }

    /// The place went: the tabs and the "+" of the workspace are back, before it shows again.
    private func giveBack() {
        guard let owner else { return }
        for panel in drawers { owner.dock.register(panel) }
        drawers = []
        owner.dock.plusSource = plusBefore
        plusBefore = nil
    }

    /// The agents of "+" in Chief's place: those a thread runs on, the one a new thread takes first.
    private func plusAgents() -> [DockPlusSource.Agent]? {
        guard case .shown(let hostID, let workspaceID) = phase, let chat = owner?.chat else { return nil }
        let lines = AgentChoices.lines(
            agents: chat.agents(onHost: hostID).filter(Self.runsChief), statuses: chat.part5.statuses[hostID] ?? [:], hostName: hostName(hostID))
        let first = defaultAgent(workspaceID: workspaceID, onHost: hostID)
        let agents = lines.map { DockPlusSource.Agent(id: $0.id, name: $0.name, isBlocked: $0.isBlocked) }
        return agents.filter { $0.id == first } + agents.filter { $0.id != first }
    }

    /// While the host's lists do not hold what it made: each change of the work looks again, once it is drawn.
    private func waitForLists() {
        guard watch == nil, let work = owner?.work else { return }
        watch = work.objectWillChange.receive(on: RunLoop.main).sink { [weak self] _ in
            MainActor.assumeIsolated { self?.follow() }
        }
    }

    /// The work changed: a place that waits for the host's lists looks again.
    func follow() {
        guard case .opening(let hostID, _) = phase, asking[hostID] == nil else {
            watch = nil
            return
        }
        advance(onHost: hostID)
    }

    // MARK: What shows

    /// The phase changed: the title bar, the notice and the Sidebar follow.
    private func phaseChanged(from before: Phase) {
        guard let owner else { return }
        owner.root.chiefHost = isOn ? hostName(phase.hostID) : nil
        if let notice = notice() {
            let stage = self.stage ?? ChiefStage(dock: owner.dock, style: style)
            stage.show(notice)
            if self.stage == nil {
                owner.root.addSubview(stage, positioned: .above, relativeTo: owner.dock)
                self.stage = stage
            }
            stage.place()
        } else {
            stage?.removeFromSuperview()
            stage = nil
        }
        // For a thread, enter lays out the window once the new workspace is in place.
        if stage != nil || phase == .off { owner.root.layoutSubtreeIfNeeded() }
        if (before != .off) != isOn {
            NotificationCenter.default.post(name: ChiefEvents.didChange, object: owner.window, userInfo: [ChiefEvents.onKey: isOn])
        }
    }

    /// The name of a host as its chip says it; "" with none.
    private func hostName(_ hostID: String?) -> String {
        guard let hostID else { return "" }
        return owner?.work?.hosts().first { $0.chip.id == hostID }?.chip.name ?? hostID
    }

    /// What the notice says in this phase; `nil` when none stands.
    func notice() -> ChiefNotice.Content? {
        let host = hostName(phase.hostID)
        switch phase {
        case .off, .shown:
            return nil
        case .noHost:
            return ChiefNotice.Content(text: ChiefText.noHost, working: false)
        case .outdated:
            return ChiefNotice.Content(text: ChiefText.outdated(host), working: false)
        case .opening(_, let step):
            return ChiefNotice.Content(text: step == .open ? ChiefText.opening(host) : ChiefText.firstThread(host), working: true)
        case .failed(_, let words, let step):
            return ChiefNotice.Content(
                text: step == .open ? ChiefText.notOpened(host) : ChiefText.noThread(host), detail: words, working: false,
                retry: { [weak self] in self?.retry() })
        }
    }
}

// MARK: - The notice

/// The notice of the place, where the workspace goes: beside the Sidebar, over the dock, as Home's stage is placed.
@MainActor
final class ChiefStage: NSView, DockRootOverlay {
    private weak var dock: DockView?
    private let style: StyleModel
    private let edges = DockGroupEdges()
    private let page: NSHostingView<ChiefNotice>

    init(dock: DockView, style: StyleModel) {
        self.dock = dock
        self.style = style
        page = NSHostingView(rootView: ChiefNotice(content: ChiefNotice.Content(text: "", working: false), tokens: style.tokens))
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier(ChiefID.place)
        wantsLayer = true
        layer?.masksToBounds = true
        page.frame = bounds
        page.autoresizingMask = [.width, .height]
        addSubview(page)
        addSubview(edges)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(ChiefText.title)
        applyColors()
        NotificationCenter.default.addObserver(self, selector: #selector(styleChanged(_:)), name: StyleModel.didChange, object: style)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    func show(_ content: ChiefNotice.Content) {
        page.rootView = ChiefNotice(content: content, tokens: style.tokens)
    }

    @objc private func styleChanged(_ note: Notification) {
        page.rootView = ChiefNotice(content: page.rootView.content, tokens: style.tokens)
        applyColors()
    }

    private func applyColors() {
        let tokens = style.tokens
        layer?.cornerRadius = tokens.flush ? 0 : tokens.panelRadius
        edges.tokens = tokens
        edges.needsDisplay = true
        needsDisplay = true
    }

    func place(in bounds: CGRect) {
        place()
    }

    /// Where Home goes: beside the Sidebar, else the whole room of the groups (`HomeStage.rect`).
    func place() {
        guard let dock, let parent = superview else { return }
        let rect = dock.convert(HomeStage.rect(in: dock), to: parent)
        if rect != frame { frame = rect }
    }

    override func layout() {
        super.layout()
        edges.frame = bounds
    }

    override func draw(_ dirtyRect: NSRect) {
        style.tokens.work.color().setFill()
        bounds.fill()
    }

    /// The clicks of the notice stay in it: none reaches the workspace behind. A point that SwiftUI gives to none of
    /// its views of the notice (its empty room) is the stage's own.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard frame.contains(point) else { return nil }
        if let hit = super.hitTest(point), hit !== self, hit.isDescendant(of: self) { return hit }
        return self
    }

    override func mouseDown(with event: NSEvent) {}
}

/// Chief's mark, then one sentence; a failure adds the host's own words and Retry.
struct ChiefNotice: View {
    struct Content {
        var text: String
        var detail: String?
        /// A command is on its way: the mark twinkles.
        var working: Bool
        var retry: (@MainActor () -> Void)?
    }

    let content: Content
    let tokens: StyleTokens
    @State private var hovered = false

    var body: some View {
        VStack(spacing: 0) {
            ChiefMark(color: Color(tokens.accent), size: ChiefMetrics.noticeMark, working: content.working)
                .padding(.bottom, 20)
            Text(content.text)
                .font(Font(tokens.displayFont(DockMetrics.contentTitle) as CTFont))
                .foregroundStyle(Color(tokens.text))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier(ChiefID.placeText)
            if let detail = content.detail, !detail.isEmpty {
                Text(detail)
                    .font(tokens.ui(DockMetrics.contentText))
                    .foregroundStyle(Color(tokens.soft))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .padding(.top, DockMetrics.contentTitleGap)
                    .accessibilityIdentifier(ChiefID.placeDetail)
            }
            if let retry = content.retry {
                Button(action: retry) {
                    Text(ChiefText.retry)
                        .font(tokens.ui(DockMetrics.contentText, .medium))
                        .foregroundStyle(Color(tokens.text))
                        .padding(.horizontal, 14)
                        .frame(height: 30)
                        .background(
                            RoundedRectangle(cornerRadius: tokens.corner(tokens.spec.buttonRadius, height: 30), style: .continuous)
                                .fill(hovered ? tokens.pressShade : tokens.tintShade))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hovered = $0 }
                .padding(.top, 20)
                .accessibilityIdentifier(ChiefID.retry)
            }
        }
        .frame(maxWidth: ChiefMetrics.noticeWidth)
        .padding(DockMetrics.contentInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
    }
}
