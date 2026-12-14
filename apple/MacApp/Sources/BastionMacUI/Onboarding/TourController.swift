import AppKit
import BastionKit

// Card A962. The one-minute tour (docs/SWIFT-PORT.md step 3, part 2), as the
// web's draft plays it (testing-ui/app/onboarding/tour/stage.tsx, card A950).
// It plays in a dock window on the fixture's sample workspace: the window
// starts with one tab, the chat, and each step adds one panel where the
// default layout puts it, with a travel, then does one real thing in it with
// a drawn pointer: Allow on the approval card, a click on a changed file, a
// command typed in the terminal, a click on a line of the diff, the command
// bar. It ends on the full default layout. Nothing goes to a host: the chat's
// answer, its reply and the terminal's lines are the sample's
// (`TourSample`), and the person's mouse is never moved.
//
// Any step can be skipped (Next, →), played again (←), or the whole tour
// skipped (Skip the tour, Esc). A jump first puts the window in the state the
// steps before it leave, at once, then plays the step. With Reduce motion
// (`Motion`) panels appear with no travel and the pointer jumps.

@MainActor
public final class TourController {
    public enum Ending: Equatable, Sendable {
        /// "Start your first agent".
        case startAgent
        /// The tour was stopped from outside (its window closed).
        case stopped
    }

    /// Thrown into a step that is no longer the one in front: a jump, a skip, a stop.
    private struct Stopped: Error {}

    /// How long a finished step stays before the tour goes on by itself, in ms.
    static let read: Double = 3600

    public let window: DockWindowController
    private let style: StyleModel
    public private(set) var at: TourStepID = .chat
    var status: TourCardView.Status = .run
    /// The tour goes on by itself after each step; paused, it waits for Next.
    public private(set) var isPlaying = true
    /// True from `start` until "Start your first agent" or `stop`.
    public private(set) var isActive = false
    /// Real time is 1. A test gives 0: no wait, no travel, no glide.
    public var pace: Double = 1
    /// Whether things move: the owner's Motion over the Mac's Reduce motion. A test gives its own.
    public var moves: () -> Bool = { Motion.moves }
    /// Under the last card's buttons: where the first agent starts (`TourText.destination`). `nil`: no line.
    public var destination: String?
    public var onEnd: ((Ending) -> Void)?
    /// For the pictures: the moment of the step in front to stop at ("shot", "handoff"), and what to do there
    /// (called once, with how long what still moves needs to settle).
    public var mark: String?
    public var onHold: ((_ settle: TimeInterval) -> Void)?

    let travel: DockTravel
    let dim = DockDimView()
    let layer = TourLayerView()
    /// The chats' states while the tour plays, over the sample's own.
    private(set) var states: [String: ChatState] = [:]
    /// The answer the approval got, and whether it was the person's own click.
    private(set) var answer: (allow: Bool, byPerson: Bool)?
    /// The person pressed something in the window during this step: the keys are then where they put them.
    private var touched = false
    /// Card A962b. The person clicked in the sample since the tour started: a text they put the keyboard in (the
    /// chat's composer, a field) keeps it from step to step.
    private(set) var clickedIn = false
    /// Card A962b. The command bar is open because the tour opened it (step 5): Esc and the arrows stay the tour's.
    private var ownsBar = false
    private var token = 0
    private var run: Task<Void, Never>?
    /// The step whose end the window shows now: the next one goes on from it with no rebuild.
    private var warm: TourStepID?
    private var held = false
    private var handOff = false
    /// What the approval card's own Allow and Deny call while the tour plays: the person's answer, to the tour.
    private lazy var answers = TourAnswers { [weak self] allow in self?.answered(allow: allow, byPerson: true) }
    private var hiddenDiff: NSView?
    private var insetBase: CGFloat?
    private var terminal: DockTerminalView?
    nonisolated(unsafe) private var mouseMonitor: Any?
    nonisolated(unsafe) private var keyMonitor: Any?
    /// Card A962b. Where the window's keyboard goes: a chat that comes in front gives its composer the keyboard by
    /// itself, and the tour takes it back unless the person put it there.
    private var keyboardWatch: NSKeyValueObservation?
    private var cardGlide: TourGlide?
    private var diffGlide: TourGlide?
    private let title: (title: String, branch: String, detail: String)

    // The sample's tabs.
    static let chat = DockChatHost.panelID(TourSample.chatID)
    static let changes = DockReviewHost.panelID(.changes)
    static let tests = "term:\(TourSample.terminalID)"
    static let workspaces = DockWorkShell.panelID

    /// A tour on the sample dock window `window` (`Fixture.dockWindow`), in the theme of `style`.
    public init(window: DockWindowController, style: StyleModel) {
        self.window = window
        self.style = style
        travel = DockTravel(dock: window.dock)
        title = (window.root.title, window.root.branch, window.root.detail)
        if let chat = window.chat {
            // Card A962d. The sample follows no chat in the background (A966): it has no host, and looks up none.
            chat.followsInBackground = false
            let base = chat.sampleState
            chat.sampleState = { [weak self] id in self?.states[id] ?? base(id) }
            // The chat's record follows its turn too: its tab, its row in the list and the dots say what it says.
            let hosts = chat.hosts
            chat.hosts = { [weak self] in self?.following(hosts()) ?? hosts() }
        }
        if let work = window.work {
            let hosts = work.hosts
            work.hosts = { [weak self] in self?.following(hosts()) ?? hosts() }
        }
        layer.onKey = { [weak self] event in self?.handleKey(event) ?? false }
        layer.card.onSkip = { [weak self] in self?.skip() }
        layer.card.onNext = { [weak self] in self?.next() }
        layer.card.onStart = { [weak self] in self?.finish(.startAgent) }
        layer.card.onAgain = { [weak self] in self?.playAgain() }
        window.dock.onPlace.append { [weak self] in self?.refresh() }
        NotificationCenter.default.addObserver(self, selector: #selector(styleChanged(_:)), name: StyleModel.didChange, object: style)
    }

    // Card A962b: a tour that goes while it plays takes its monitors with it.
    deinit {
        for monitor in [mouseMonitor, keyMonitor].compactMap({ $0 }) { NSEvent.removeMonitor(monitor) }
    }

    private var dock: DockView { window.dock }
    private var root: DockRootView { window.root }
    private var animated: Bool { pace > 0 && moves() }

    @objc private func styleChanged(_ note: Notification) {
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                self?.layer.card.applyColors()
                self?.refresh()
            }
        }
    }

    // MARK: Starting and moving

    /// Starts the tour at `step`. `handOff`: the setup's "Get started" tab
    /// closes into the chat first, as when its "Start the tour" opened it.
    public func start(at step: TourStepID = .chat, handOff: Bool = false) {
        attach()
        clickedIn = false
        isActive = true
        self.handOff = handOff
        warm = nil
        go(step, fast: false)
    }

    /// Next, and →: the next step plays from its start.
    public func next() {
        guard isActive, at != .layout else { return }
        go(TourStepID(rawValue: at.rawValue + 1) ?? .layout, fast: false)
    }

    /// ←: the step before plays again from its start (the first one plays again).
    public func back() {
        guard isActive else { return }
        go(TourStepID(rawValue: max(0, at.rawValue - 1)) ?? .chat, fast: false)
    }

    /// "Skip the tour", and Esc: the end, at once.
    public func skip() {
        guard isActive, at != .layout || status != .done else { return }
        go(.layout, fast: true)
    }

    /// "Play the tour again": from the chat, the setup's tab being closed by then.
    public func playAgain() {
        handOff = false
        isActive = true
        attach()
        go(.chat, fast: false)
    }

    /// Paused, each step plays its own thing, then waits for Next.
    public func setPlaying(_ playing: Bool) {
        isPlaying = playing
        layer.card.playing = playing
    }

    /// Ends the tour from outside: its window closes.
    public func stop() {
        guard isActive else { return }
        finish(.stopped)
    }

    private func go(_ step: TourStepID, fast: Bool) {
        token += 1
        run?.cancel()
        // The run before may wait on the pointer's travel: it ends here, and that run stops at its next check.
        pointerOff()
        ownsBar = false
        let continuing = !fast && warm.map { $0.rawValue == step.rawValue - 1 } == true && !touched
        warm = nil
        at = step
        // The step in front plays from its start: it is not done yet.
        status = .run
        layer.card.setStatus(.run)
        let mine = token
        run = Task { @MainActor [weak self] in await self?.play(step, run: mine, fast: fast, continuing: continuing) }
    }

    private func play(_ step: TourStepID, run mine: Int, fast: Bool, continuing: Bool) async {
        let run = Run(tour: self, id: mine, fast: fast)
        do {
            touched = false
            held = false
            layer.card.countdown = 0
            if continuing {
                // The step before ended here and nothing else moved: the window goes on as it is.
                pointerOff()
                closeBar()
                layer.keys.show([], at: .zero)
                showCard(false)
                try await run.wait(200)
            } else {
                if !fast, animated, step != .chat || !handOff { layer.fadeFrom(root, moves: true) }
                try await prepare(step)
            }
            let byPerson = try await script(step, run)
            try run.check()
            warm = step
            setStatus(.done)
            guard step != .layout else { return }
            if !byPerson { try await run.wait(Self.read, countdown: true) }
            try run.check()
            go(TourStepID(rawValue: step.rawValue + 1) ?? .layout, fast: false)
        } catch {
            // A jump or a stop: the next run, if any, takes the window from here.
        }
    }

    /// The tour's clock and checks for one run.
    @MainActor
    private final class Run {
        unowned let tour: TourController
        let id: Int
        let fast: Bool

        init(tour: TourController, id: Int, fast: Bool) {
            self.tour = tour
            self.id = id
            self.fast = fast
        }

        var animated: Bool { !fast && tour.animated }

        func check() throws {
            if tour.token != id || !tour.isActive { throw Stopped() }
        }

        /// Waits `ms` of the tour's time. `countdown`: the time before going on, shown on Next; paused, it stands.
        func wait(_ ms: Double, countdown: Bool = false) async throws {
            try check()
            guard !fast, tour.pace > 0 else {
                // No time passes, but a paused tour still waits for Next before it goes on.
                while countdown && !tour.isPlaying && !fast {
                    try? await Task.sleep(for: .milliseconds(10))
                    try check()
                }
                await Task.yield()
                try check()
                return
            }
            let total = ms / 1000 * tour.pace
            var left = total
            var last = ProcessInfo.processInfo.systemUptime
            while left > 0 {
                try? await Task.sleep(for: .milliseconds(16))
                try check()
                let now = ProcessInfo.processInfo.systemUptime
                if !(countdown && !tour.isPlaying) { left -= now - last }
                // The chat may have given its turn a new list since: its Allow answers through the tour still.
                if tour.at == .chat { tour.interceptAnswers() }
                last = now
                if countdown { tour.layer.card.countdown = CGFloat(1 - max(0, left) / total) }
            }
        }
    }

    // MARK: The window as the steps before a step leave it

    /// At once: the chat alone, then each panel in its place; the chat's state, the terminal and the open file.
    private func prepare(_ step: TourStepID) async throws {
        travel.finish()
        pointerOff()
        closeBar()
        layer.keys.show([], at: .zero)
        showCard(false)
        dim.show(nil, animated: false)
        showDiff(true, animated: false)
        answer = nil
        setRoom(nil)
        states[TourSample.chatID] = step == .chat ? TourSample.thinking() : TourSample.answered(allow: true, ran: true)
        if step != .chat { answer = (true, false) }
        useTerminal(ran: step.rawValue > TourStepID.terminal.rawValue)
        let base = Self.layout(before: step)
        travel.change(to: base, arrivingFrom: nil, moves: false)
        dock.needsLayout = true
        dock.layoutSubtreeIfNeeded()
        root.show(title: title.title, branch: title.branch, detail: title.detail)
        if step == .palette { window.review?.send(.openLine(path: TourSample.fix, line: TourSample.fixInFile)) }
        if step == .layout { window.review?.openFile(TourSample.route, line: nil) }
        renderChat()
        hideHeaderRight()
        takeKeys()
    }

    /// The layout the steps before `step` leave, with no file tab (the review opens those).
    static func layout(before step: TourStepID) -> DockLayout {
        switch step {
        case .chat, .changes: DockLayout.standard(left: [], middle: [chat], right: [], bottom: [])
        case .terminal: DockLayout.standard(left: [], middle: [chat], right: [changes], bottom: [])
        case .editor, .palette, .layout: DockLayout.standard(left: [], middle: [chat], right: [changes], bottom: [tests])
        }
    }

    /// The default layout of the sample (the dock's `standard`, the one "Reset the layout" goes back to),
    /// with `files` as tabs after the chats and the chat in front: where the tour ends.
    func endLayout(files: [String]) -> DockLayout {
        var layout = dock.standard
        let home = layout.group(holding: Self.chat)?.id
        for file in files { layout.add(file, to: home) }
        layout.activate(Self.chat)
        return layout
    }

    // MARK: The steps

    /// Plays one step. True when the person's own click finished it: the tour goes on at once.
    private func script(_ step: TourStepID, _ run: Run) async throws -> Bool {
        switch step {
        case .chat: return try await chatStep(run)
        case .changes: try await changesStep(run)
        case .terminal: try await terminalStep(run)
        case .editor: try await editorStep(run)
        case .palette: try await paletteStep(run)
        case .layout: try await layoutStep(run)
        }
        return false
    }

    /// 1. Approvals. The setup's tab closes into the chat; the turn streams and asks; the pointer clicks Allow.
    private func chatStep(_ run: Run) async throws -> Bool {
        if handOff, !run.fast {
            handOff = false
            try await handOffStep(run)
        }
        showCard(true)
        try await run.wait(650)
        if run.animated {
            for (index, said) in TourSample.streamStops().enumerated() {
                states[TourSample.chatID] = TourSample.streaming(said)
                renderChat()
                try await run.wait(Double(34 + (index * 37) % 5 * 8))
            }
            try await run.wait(140)
        }
        if answer == nil {
            states[TourSample.chatID] = TourSample.asking()
            renderChat()
        }
        try await run.wait(800)
        if answer == nil, let allow = view(ChatBlockID.allow(TourSample.requestID)) {
            try await point(at: allow, spot: (0.6, 0.62), ring: true, run)
            try await hold("shot", run)
            if answer == nil {
                try await press(run)
                answered(allow: true, byPerson: false)
            }
        }
        // The person's own Allow (or Deny) may have come at any moment: the turn is answered either way.
        if answer == nil { answered(allow: true, byPerson: false) }
        // Nothing starts after a Deny: the card says what happens instead.
        setStatus(.wait, saying: answer?.allow == false ? TourText.denied : nil)
        try await run.wait(1800)
        if let answer { states[TourSample.chatID] = TourSample.answered(allow: answer.allow, ran: true) }
        renderChat()
        setStatus(.run)
        try await run.wait(500)
        return answer?.byPerson == true
    }

    /// The first moment, from the setup: its tab, done, gets the chat tab beside it, then closes into it.
    private func handOffStep(_ run: Run) async throws {
        let holder = GetStartedSampleHolder(model: GetStartedSample.model("done"))
        holder.view.tourIsBuilt = true
        let panel = DockPanel(id: GetStartedController.panelID, title: GetStartedText.tabTitle, isWork: true, view: holder.view)
        dock.register(panel)
        travel.change(to: DockLayout.standard(left: [], middle: [panel.id], right: [], bottom: []), arrivingFrom: nil, moves: false)
        root.show(title: "Bastion", branch: "", isBranch: false)
        showCard(false)
        try await run.wait(700)
        dock.change { layout in
            layout.add(Self.chat, to: layout.group(holding: panel.id)?.id)
            layout.activate(panel.id)
        }
        try await hold("handoff", run)
        try await run.wait(650)
        layer.fadeFrom(root, moves: run.animated)
        dock.change { $0.close(panel.id) }
        dock.forget(panel.id)
        root.show(title: title.title, branch: title.branch, detail: title.detail)
        hideHeaderRight()
        renderChat()
        withExtendedLifetime(holder) {}
        try await run.wait(300)
    }

    /// 2. Review. Changes joins at the right of the chat; a click on the fix opens its diff.
    private func changesStep(_ run: Run) async throws {
        showDiff(false, animated: false)
        travel.change(to: Self.layout(before: .terminal), arrivingFrom: .right, moves: run.animated)
        try await run.wait(DockTravel.duration * 1000)
        showCard(true)
        try await run.wait(700)
        if let row = view(ChangesID.file(TourSample.fix)) {
            try await point(at: row, spot: (0.28, 0.55), ring: false, run)
            try await press(run)
        }
        window.review?.send(.select(TourSample.fix))
        showDiff(true, animated: run.animated)
        try await run.wait(900)
        try await hold("shot", run)
    }

    /// 3. Machines. The terminal joins under Changes; the pointer clicks into it, the command is typed and its tests run.
    private func terminalStep(_ run: Run) async throws {
        useTerminal(ran: false)
        travel.change(to: Self.layout(before: .editor), arrivingFrom: .bottom, moves: run.animated)
        try await run.wait(DockTravel.duration * 1000)
        showCard(true)
        try await run.wait(500)
        if let terminal {
            let rect = terminal.convert(terminal.bounds, to: root)
            try await point(at: CGRect(x: rect.minX + 24, y: rect.minY + 4, width: 220, height: 22), spot: (0.5, 0.6), ring: false, run)
            try await press(run)
            try await run.wait(240)
        }
        pointerOff()
        for (index, letter) in TourText.command.enumerated() {
            feed(String(letter))
            try await run.wait(index == 0 ? 260 : Double(46 + (index * 37) % 5 * 10))
        }
        try await run.wait(280)
        setStatus(.wait)
        for (index, line) in TourSample.output.enumerated() {
            feed("\r\n" + line)
            if index == 6 { try await hold("shot", run, settle: 0.12) }
            try await run.wait(index == 0 ? 420 : line.contains("✔") || line.contains("▶") ? 150 : line.isEmpty ? 60 : 90)
        }
        feed("\r\n" + TourSample.prompt)
        setStatus(.run)
        try await run.wait(400)
    }

    /// 4. Editor. A click on the line the agent fixed, in the diff, opens the file there, as a tab beside the chat.
    private func editorStep(_ run: Run) async throws {
        showCard(true)
        try await run.wait(600)
        if let line = diffLine(TourSample.fixLine) {
            try await point(at: line, spot: (0.3, 0.55), ring: false, run)
            try await press(run)
        }
        window.review?.send(.openLine(path: TourSample.fix, line: TourSample.fixInFile))
        setRoom(nil)
        refresh()
        // The picture is taken while the line the agent fixed still glows.
        try await hold("shot", run, settle: 0.15)
        try await run.wait(1400)
    }

    /// 5. Command bar. ⌘P shows as keys, the bar opens, "standings" is typed, and route.ts is chosen.
    private func paletteStep(_ run: Run) async throws {
        showCard(true)
        try await run.wait(500)
        if run.animated {
            layer.keys.show(["⌘", "P"], at: CGPoint(x: root.bounds.midX, y: (root.bounds.height * 0.6).rounded()))
            try await run.wait(620)
        }
        window.openPalette("", animated: run.animated)
        ownsBar = true
        raise()
        try await run.wait(240)
        layer.keys.show([], at: .zero)
        try await run.wait(200)
        let palette = window.palette
        let word = TourText.search
        for index in word.indices {
            palette.setText(String(word[...index]))
            refresh()
            try await run.wait(Double(58 + (word.distance(from: word.startIndex, to: index) * 37) % 5 * 11))
        }
        if !run.animated { palette.setText(word) }
        try await run.wait(450)
        guard let row = palette.items.firstIndex(where: { $0.label == (TourSample.route as NSString).lastPathComponent }) else { return }
        if let card = palette.card, let rect = card.list.rect(ofRow: row) {
            try await point(at: card.list.convert(rect, to: root), spot: (0.26, 0.58), ring: false, run)
        }
        try await hold("shot", run)
        try await press(run)
        palette.run(row)
        takeKeys()
        try await run.wait(1100)
    }

    /// 6. Layout. The rest of the default layout arrives: Workspaces at the left, the other tools, chats and
    /// terminal as tabs of their groups. The window is the person's own from here.
    private func layoutStep(_ run: Run) async throws {
        pointerOff()
        closeBar()
        let files = dock.model.panels.filter { $0.hasPrefix("file:") }
        var arriving = dock.model
        arriving = Self.withWorkspaces(arriving)
        travel.change(to: arriving, arrivingFrom: .left, moves: run.animated)
        try await run.wait(DockTravel.duration * 1000 + 160)
        dock.change { $0 = endLayout(files: files) }
        try await run.wait(240)
        renderChat()
        setStatus(.done)
        showCard(true)
        try await run.wait(500)
        try await hold("shot", run)
    }

    /// `layout` with the tab Workspaces in a group of its own at the left, as wide as the default's.
    static func withWorkspaces(_ layout: DockLayout) -> DockLayout {
        guard layout.group(holding: workspaces) == nil else { return layout }
        let middle = layout.group(holding: chat)?.tabs ?? [chat]
        let right = layout.group(holding: changes)?.tabs ?? []
        let bottom = layout.group(holding: tests)?.tabs ?? []
        var next = DockLayout.standard(left: [workspaces], middle: middle, right: right, bottom: bottom)
        if let front = layout.group(holding: chat)?.active { next.activate(front) }
        return next
    }

    // MARK: The answer of the approval

    /// The hosts with the record of the sample's chat as the tour's state of it says: at work, asking, or done.
    private func following(_ hosts: [WorkHost]) -> [WorkHost] {
        guard isActive, let state = states[TourSample.chatID] else { return hosts }
        return hosts.map { host in
            var work = host.work
            guard let index = work.chats.firstIndex(where: { $0.chatID == TourSample.chatID }) else { return host }
            work.chats[index].state = state.chat.state
            work.chats[index].pendingApprovals = UInt32(clamping: state.approvals.count)
            work.chats[index].lastSeq = state.lastSeq
            return WorkHost(chip: host.chip, work: work)
        }
    }

    /// The approval is answered: by the tour's pointer, or by the person's own click (`byPerson`), which
    /// the tour takes as it is. The command "runs" on the sample only: no host is asked.
    func answered(allow: Bool, byPerson: Bool) {
        guard answer == nil else { return }
        answer = (allow, byPerson)
        states[TourSample.chatID] = TourSample.answered(allow: allow, ran: false)
        renderChat()
        if byPerson { pointerOff() }
    }

    /// The approval card's own buttons answer through the tour while it plays: a click there is the person's,
    /// and it goes to no host. The card is drawn again at each render, with new buttons: each new one is taken.
    fileprivate func interceptAnswers() {
        guard isActive, at == .chat, answer == nil else { return }
        for (id, selector) in [(ChatBlockID.allow(TourSample.requestID), #selector(TourAnswers.allow(_:))), (ChatBlockID.deny(TourSample.requestID), #selector(TourAnswers.deny(_:)))] {
            for case let button as NSButton in views(id) where button.target !== answers {
                button.target = answers
                button.action = selector
            }
        }
    }

    // MARK: The pointer

    private func point(at view: NSView, spot: (CGFloat, CGFloat), ring: Bool, _ run: Run) async throws {
        try await point(at: view.convert(view.bounds, to: root), spot: spot, ring: ring, run)
        if ring { layer.pointer.needsDisplay = true }
    }

    /// The pointer travels to a thing (a rect of the window), a little right of and below its middle, as a hand lands.
    private func point(at rect: CGRect, spot: (CGFloat, CGFloat), ring: Bool, _ run: Run) async throws {
        try run.check()
        guard !run.fast else { return }
        let target = CGPoint(x: rect.minX + rect.width * spot.0, y: rect.minY + min(rect.height * spot.1, rect.height - 4))
        let moves = run.animated
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            layer.pointer.move(to: target, ring: ring ? rect : nil, moves: moves) { done.resume() }
        }
        try run.check()
        try await run.wait(220)
    }

    private func press(_ run: Run) async throws {
        try run.check()
        guard !run.fast else { return }
        layer.pointer.press(moves: run.animated)
        try await run.wait(110)
    }

    private func pointerOff() {
        layer.pointer.hide()
    }

    // MARK: The card and the light

    private func setStatus(_ status: TourCardView.Status, saying: String? = nil) {
        self.status = status
        layer.card.setStatus(status, saying: saying)
        refresh()
    }

    /// Shows the card of the step in front, placed before it shows so it rises where it belongs.
    private func showCard(_ shown: Bool) {
        let card = layer.card
        guard shown else {
            cardGlide?.stop()
            card.isHidden = true
            dim.show(nil, animated: animated)
            return
        }
        let wasHidden = card.isHidden
        card.show(TourText.step(at), index: at.rawValue, count: TourText.steps.count, status: status, isEnd: at == .layout, destination: destination)
        card.playing = isPlaying
        card.isHidden = false
        if at == .chat || at == .changes || at == .terminal {
            setRoom(Self.cardRoom)
        } else if at == .layout, let composer = composerRect() {
            // The last card stands in the message box's place, taller than it: the chat makes the difference.
            setRoom(card.height(forCardWidth: composer.width) - 2 * TourCardView.room - composer.height + 20)
        }
        refresh(rising: wasHidden)
    }

    /// The room the chat makes above its message box for the card: as tall as the tallest card, so it never changes under it.
    static let cardRoom: CGFloat = 196

    /// Places the card and the light: where the card covers no word of the panel shown nor of the chat's last
    /// turn, and the light on the panel of the step (Figma's coach marks dim the rest the same way).
    func refresh(rising: Bool = false) {
        guard isActive, layer.superview != nil else { return }
        hideHeaderRight()
        interceptAnswers()
        let card = layer.card
        if !card.isHidden, let frame = cardFrame() {
            let goal = frame.integral
            if rising, animated {
                cardGlide?.stop()
                let from = goal.offsetBy(dx: 0, dy: 8)
                card.frame = from
                card.alphaValue = 0
                let glide = TourGlide(duration: 0.3) { [weak card] share in
                    card?.frame = DockEase.mix(from, goal, share)
                    card?.alphaValue = CGFloat(share)
                }
                cardGlide = glide
                glide.run(moves: true)
            } else if card.frame != goal, cardGlide?.isRunning != true {
                if animated, !card.frame.isEmpty, card.alphaValue > 0.99 {
                    let from = card.frame
                    let glide = TourGlide(duration: 0.5) { [weak card] share in card?.frame = DockEase.mix(from, goal, share) }
                    cardGlide = glide
                    glide.run(moves: true)
                } else {
                    card.alphaValue = 1
                    card.frame = goal
                }
            }
        }
        dim.show(card.isHidden ? nil : focus(), animated: animated)
        alignChatWhenPlaced()
    }

    /// Where the card goes now, in the window (with the room of its shadow).
    func cardFrame() -> CGRect? {
        guard let chatGroup = groupRect(holding: Self.chat) else { return nil }
        let room = TourCardView.room
        let composer = composerRect()
        if at == .layout, let composer {
            // The end takes the message box's own place and width: what comes next is the first message.
            let height = layer.card.height(forCardWidth: composer.width)
            return CGRect(x: composer.minX - room, y: composer.maxY - (height - room), width: composer.width + 2 * room, height: height)
        }
        let width = TourCardView.width + 2 * room
        let height = layer.card.height(forCardWidth: TourCardView.width)
        if at.rawValue <= TourStepID.terminal.rawValue, let composer {
            return CGRect(x: chatGroup.maxX - 24 - TourCardView.width - room, y: composer.minY - Self.cardGap - (height - room), width: width, height: height)
        }
        let column = groupRect(holding: Self.tests) ?? groupRect(holding: Self.changes) ?? chatGroup
        return CGRect(x: column.maxX - 16 - TourCardView.width - room, y: column.maxY - 16 - (height - room), width: width, height: height)
    }

    /// What the light falls on in each step: the turn that asks, the panel it adds, the command bar. Nothing at the end.
    func focus() -> CGRect? {
        switch at {
        case .chat:
            let rows = ["text-2", "tool-6"].compactMap { view(ChatListID.row($0)) }.map { $0.convert($0.bounds, to: root) }
            let group = groupRect(holding: Self.chat)
            guard answer == nil, view(ChatBlockID.allow(TourSample.requestID)) != nil, var turn = rows.first else { return group }
            for row in rows.dropFirst() { turn = turn.union(row) }
            return group.map { turn.insetBy(dx: -14, dy: -14).intersection($0) } ?? turn
        case .changes: return groupRect(holding: Self.changes)
        case .terminal: return groupRect(holding: Self.tests)
        case .editor: return groupRect(holding: Self.chat)
        case .palette:
            if let card = window.palette.card, card.superview != nil { return card.convert(card.cardRect, to: root) }
            return groupRect(holding: Self.chat)
        case .layout: return nil
        }
    }

    private func groupRect(holding panel: String) -> CGRect? {
        guard let id = dock.model.group(holding: panel)?.id, let rect = dock.placement.rect(of: id) else { return nil }
        return dock.convert(rect, to: root)
    }

    /// The box of the chat's message box, in the window, while the chat is in front.
    private func composerRect() -> CGRect? {
        guard let pane = window.chat?.slots[TourSample.chatID]?.pane, pane.window != nil, !pane.isHiddenOrHasHiddenAncestor else { return nil }
        let composer = pane.composer
        let frame = composer.convert(composer.bounds, to: root)
        let width = min(frame.width - 2 * Theme.Chat.composerSidePadding, Theme.Chat.composerMaxWidth)
        guard width > 200 else { return nil }
        let bottom = frame.maxY - Theme.Chat.composerBottomPadding
        return CGRect(x: (frame.midX - width / 2).rounded(), y: frame.minY, width: width, height: bottom - frame.minY)
    }

    private var tourRoom: CGFloat?
    private var alignmentPending = false

    // AppKit finishes resizing table rows after placement of the dock.
    private func alignChatWhenPlaced() {
        guard tourRoom != nil, !alignmentPending else { return }
        alignmentPending = true
        DispatchQueue.main.async { [weak self] in
            self?.alignmentPending = false
            self?.alignChat()
        }
    }

    private func alignChat() {
        guard isActive, !layer.card.isHidden, let room = tourRoom, let base = insetBase,
              let list = window.chat?.slots[TourSample.chatID]?.pane.list,
              let scroll = descendant(NSScrollView.self, of: list),
              let table = scroll.documentView as? NSTableView, table.isFlipped else { return }
        let clip = scroll.contentView
        let height = clip.bounds.height
        let top = table.frame.height + scroll.contentInsets.bottom - height
        // Hand scrolling owns the position until the tour returns to the bottom.
        guard height > 0, top > 0, top.rounded() == clip.bounds.minY.rounded() else { return }
        let blocks = TourChatEdge.blocks(in: table)
        let natural = table.frame.height + base + room - height
        let delta = TourChatEdge.adjustment(top: natural, blocks: blocks, spare: min(room, Self.cardGap))
        guard delta != 0 || natural <= 0 || blocks.contains(where: { $0.minY < top && $0.maxY > top }) else { return }
        let bottom = base + room + delta
        guard bottom < height, bottom != scroll.contentInsets.bottom else { return }
        var insets = scroll.contentInsets
        insets.bottom = bottom
        scroll.contentInsets = insets
        list.scrollToBottom()
    }

    private static let cardGap: CGFloat = 16

    /// The chat makes room under its last turn: `room` more than its own bottom space, or none.
    private func setRoom(_ room: CGFloat?) {
        tourRoom = room
        guard let list = window.chat?.slots[TourSample.chatID]?.pane.list,
            let scroll = list.subviews.lazy.compactMap({ $0 as? NSScrollView }).first
        else { return }
        let base = insetBase ?? scroll.contentInsets.bottom
        insetBase = base
        var insets = scroll.contentInsets
        insets.bottom = base + (room ?? 0)
        guard insets.bottom != scroll.contentInsets.bottom else { return }
        scroll.contentInsets = insets
        list.scrollToBottom()
    }

    // MARK: The window's parts

    private func attach() {
        guard layer.superview == nil else { return }
        root.addSubview(dim, positioned: .above, relativeTo: nil)
        root.addSubview(layer, positioned: .above, relativeTo: nil)
        dim.place(in: root.bounds)
        layer.place(in: root.bounds)
        mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            MainActor.assumeIsolated { self?.noticeClick(event) }
            return event
        }
        keyboardWatch = window.window?.observe(\.firstResponder) { [weak self] _, _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.keepKeys() } }
        }
        // Card A962b. In the command bar the tour opened (step 5), Esc and the arrows stay the tour's, as the web's
        // README says: the bar's own field would take them first. This monitor comes before the bar's.
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let taken = MainActor.assumeIsolated {
                guard let self, event.window === self.window.window, self.ownsBar, self.window.palette.isOpen,
                    [123, 124, 53].contains(event.keyCode)
                else { return false }
                return self.handleKey(event)
            }
            return taken ? nil : event
        }
    }

    private func detach() {
        dim.removeFromSuperview()
        layer.removeFromSuperview()
        for monitor in [mouseMonitor, keyMonitor].compactMap({ $0 }) { NSEvent.removeMonitor(monitor) }
        mouseMonitor = nil
        keyMonitor = nil
        keyboardWatch = nil
    }

    /// The tour's layer goes over the command bar the tour opened; the shade stays under it, so the bar is lit.
    private func raise() {
        root.addSubview(layer, positioned: .above, relativeTo: nil)
        layer.place(in: root.bounds)
    }

    /// The tour has the keys while nothing the person chose has them: a text the person clicked into (the chat's
    /// composer, a field of the sample) keeps the keyboard from step to step.
    private func takeKeys() {
        guard !touched, let window = window.window else { return }
        if clickedIn, let text = window.firstResponder as? NSTextView, text.isEditable { return }
        window.makeFirstResponder(layer)
    }

    /// A click of the person in the window, but on the card: the keys are where they put them from now.
    func noticeClick(_ event: NSEvent) {
        guard event.window === window.window else { return }
        let point = layer.card.convert(event.locationInWindow, from: nil)
        if !layer.card.isHidden, layer.card.cardRect.contains(point) { return }
        touched = true
        clickedIn = true
    }

    /// The sample chat's composer took the keyboard, not from the person: the tour takes it back.
    private func keepKeys() {
        guard isActive, !clickedIn, let composer = window.chat?.slots[TourSample.chatID]?.pane.composerText,
            window.window?.firstResponder === composer
        else { return }
        takeKeys()
    }

    private func closeBar() {
        ownsBar = false
        if window.palette.isOpen { window.palette.close() }
    }

    /// A first run has no pull request yet: the sample's state of the branch stays out of the title bar.
    private func hideHeaderRight() {
        if let right = root.headerRight, !right.isHidden { right.isHidden = true }
    }

    /// The chat draws the tour's state of its turn: its rows are made again from it.
    private func renderChat() {
        guard let chat = window.chat else { return }
        if let slot = chat.slots[TourSample.chatID] {
            slot.rowsAreStale = true
            chat.renderPane(slot)
        }
        chat.render()
        window.work?.render()
        interceptAnswers()
        refresh()
    }

    /// The view of the window with this identifier, when it is on the screen.
    private func view(_ id: String) -> NSView? {
        func find(_ view: NSView) -> NSView? {
            if view.identifier?.rawValue == id, !view.isHiddenOrHasHiddenAncestor { return view }
            for child in view.subviews {
                if let found = find(child) { return found }
            }
            return nil
        }
        return find(root)
    }

    /// Every view of the window with this identifier, shown or not.
    private func views(_ id: String) -> [NSView] {
        func find(_ view: NSView, into found: inout [NSView]) {
            if view.identifier?.rawValue == id { found.append(view) }
            for child in view.subviews { find(child, into: &found) }
        }
        var found: [NSView] = []
        find(root, into: &found)
        return found
    }

    /// The row of the diff whose click opens `line` of the file, in the window.
    private func diffLine(_ line: Int) -> CGRect? {
        guard let changes = descendant(ChangesDrawerView.self, of: dock.panel(Self.changes)?.view),
            let table = view(ChangesID.diff) as? NSTableView
        else { return nil }
        guard let row = changes.model.diffRows.firstIndex(where: { if case .line(_, let target) = $0 { return target == line } else { return false } })
        else { return nil }
        table.scrollRowToVisible(row)
        return table.convert(table.rect(ofRow: row), to: root)
    }

    /// The diff under the list of changed files: hidden until the click opens it.
    private func showDiff(_ shown: Bool, animated: Bool) {
        if !shown {
            guard let table = view(ChangesID.diff), let scroll = table.enclosingScrollView ?? table.superview else { return }
            scroll.isHidden = true
            hiddenDiff = scroll
            return
        }
        guard let scroll = hiddenDiff else { return }
        hiddenDiff = nil
        scroll.isHidden = false
        guard animated else { return }
        scroll.alphaValue = 0
        diffGlide?.stop()
        let glide = TourGlide(duration: 0.42) { [weak scroll] share in scroll?.alphaValue = CGFloat(share) }
        diffGlide = glide
        glide.run(moves: true)
    }

    /// The sample's terminal "tests": the prompt alone, or with the command that ran and its lines.
    private func useTerminal(ran: Bool) {
        let old = dock.panel(Self.tests)
        let view = DockTerminalView(feed: Data((ran ? TourSample.ranAll : TourSample.prompt).utf8), style: style)
        terminal = view
        dock.register(DockPanel(id: Self.tests, title: old?.title ?? "tests", aside: old?.aside, monospaced: true, view: view))
    }

    private func feed(_ text: String) {
        terminal?.surface.feed(Data(text.utf8))
    }

    // MARK: Keys

    /// → and ← move between steps, Esc skips to the end (and does nothing on the last step). Card A962b: while the
    /// sample's approval asks, Return and Esc are the person's Allow and Deny, as in a chat.
    func handleKey(_ event: NSEvent) -> Bool {
        guard isActive, event.modifierFlags.intersection([.command, .option, .control]).isEmpty else { return false }
        if at == .chat, answer == nil, [36, 76, 53].contains(event.keyCode), states[TourSample.chatID]?.approvals.isEmpty == false {
            answered(allow: event.keyCode != 53, byPerson: true)
            return true
        }
        switch event.keyCode {
        case 124: next()
        case 123: back()
        case 53:
            guard at != .layout else { return true }
            skip()
        default: return false
        }
        return true
    }

    // MARK: Pictures

    /// The picture moment `name` of the step in front: the run stops here, once, while the picture is taken.
    private func hold(_ name: String, _ run: Run, settle: TimeInterval = 0.7) async throws {
        guard let mark, mark == name, !held else { return }
        held = true
        refresh()
        onHold?(settle)
        while true {
            try? await Task.sleep(for: .seconds(1))
            try run.check()
        }
    }

    // MARK: The end

    private func finish(_ ending: Ending) {
        token += 1
        run?.cancel()
        isActive = false
        travel.finish()
        pointerOff()
        closeBar()
        cardGlide?.stop()
        layer.card.isHidden = true
        dim.show(nil, animated: false)
        setRoom(nil)
        showDiff(true, animated: false)
        detach()
        if ending == .startAgent { window.chat?.focusComposer() }
        onEnd?(ending)
    }
}

/// The first view of type `T` under `view`, `view` itself included.
@MainActor
func descendant<T: NSView>(_ type: T.Type, of view: NSView?) -> T? {
    guard let view else { return nil }
    if let match = view as? T { return match }
    for child in view.subviews {
        if let match = descendant(type, of: child) { return match }
    }
    return nil
}

// MARK: - In the app

/// Help → "Play the Tour", the Dev menu's item, and "Start the tour" of the
/// tab "Get started": the tour plays on the sample in a dock window that
/// takes the place of the app's window (its frame, in front, the app's window
/// out of the way until the end), so nothing of the person's workspaces is
/// touched and no command reaches a host (`AppCommands` turns the menu's
/// items off meanwhile). At the end the app's window comes back, and "Start
/// your first agent" goes on there.
///
/// Card A962b. A full-screen app's window stays where it is: the tour's
/// window plays over it, in its Space. The app's window becoming key (a
/// notification's click) ends the tour. The app's window takes the tour
/// window's frame back only when the person moved or resized it.
@MainActor
public final class TourPresenter {
    /// The tour on the screen, for the life of its window.
    public private(set) static var current: TourPresenter?
    /// How the tour's window comes on the screen over the app's, and goes. A test gives its own: no window is shown.
    static var presentation = Presentation.screen

    struct Presentation {
        var show: @MainActor (_ tour: NSWindow, _ app: NSWindow?) -> Void
        var hide: @MainActor (_ tour: NSWindow, _ app: NSWindow?) -> Void

        static let screen = Presentation(
            show: { tour, app in
                tour.makeKeyAndOrderFront(nil)
                // A full-screen window keeps its Space: the tour plays over it there.
                if app?.styleMask.contains(.fullScreen) != true { app?.orderOut(nil) }
            },
            hide: { tour, app in
                app?.makeKeyAndOrderFront(nil)
                tour.orderOut(nil)
            })
    }

    public let tour: TourController
    private weak var app: NSWindow?
    private var observers: [NSObjectProtocol] = []
    /// The tour window's frame as it came: the app's window takes it back only if it changed.
    private var shownFrame: NSRect?
    private var closed = false

    /// Plays the tour over `app`. `startAgent`: what "Start your first agent" does in the app, once its window is back.
    @discardableResult
    public static func play(over app: NSWindow?, style: StyleModel, destination: String?, handOff: Bool, startAgent: @escaping @MainActor () -> Void) throws -> TourPresenter {
        current?.end()
        let window = try Fixture.dockWindow(style: style)
        // Card A962c. The sample's command bar keeps its recent files and commands in the run only: nothing of the
        // tour goes into the owner's settings, nor pushes a real recent file out.
        window.palette = PaletteController(owner: window, style: style, defaults: nil)
        let presenter = TourPresenter(window: window, style: style, app: app)
        presenter.tour.destination = destination
        presenter.tour.onEnd = { [weak presenter] ending in
            presenter?.close()
            if ending == .startAgent { startAgent() }
        }
        current = presenter
        if let sample = window.window {
            // Card A962c. The tour's window never goes full screen itself, nor joins one as a tab: over a full-screen
            // app's window it plays in that Space.
            sample.tabbingMode = .disallowed
            if app?.styleMask.contains(.fullScreen) == true {
                sample.collectionBehavior.remove(.fullScreenPrimary)
                sample.collectionBehavior.insert(.fullScreenAuxiliary)
            } else {
                sample.collectionBehavior.remove(.fullScreenPrimary)
                sample.collectionBehavior.insert(.fullScreenNone)
            }
            if let app { sample.setFrame(app.frame, display: false) }
            presenter.shownFrame = sample.frame
            presentation.show(sample, app)
        }
        presenter.watch()
        presenter.tour.start(at: .chat, handOff: handOff)
        return presenter
    }

    private init(window: DockWindowController, style: StyleModel, app: NSWindow?) {
        tour = TourController(window: window, style: style)
        self.app = app
    }

    /// The tour's window closes, or the app's window takes the keyboard (a notification's click): the tour ends.
    private func watch() {
        let center = NotificationCenter.default
        observers.append(
            center.addObserver(forName: NSWindow.willCloseNotification, object: tour.window.window, queue: nil) { [weak self] _ in
                MainActor.assumeIsolated { self?.end() }
            })
        if let app {
            observers.append(
                center.addObserver(forName: NSWindow.didBecomeKeyNotification, object: app, queue: nil) { [weak self] _ in
                    MainActor.assumeIsolated { self?.end() }
                })
        }
    }

    /// Ends the tour now: its window goes and the app's comes back (⌘W, a notification's click, another tour).
    public func end() {
        if tour.isActive {
            tour.stop()
        } else {
            close()
        }
    }

    /// The sample's window goes and the app's comes back, where the person put the tour's window.
    private func close() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        guard !closed else { return }
        closed = true
        if Self.current === self { Self.current = nil }
        guard let sample = tour.window.window else { return }
        if let app, sample.frame != shownFrame, !app.styleMask.contains(.fullScreen), !sample.styleMask.contains(.fullScreen) {
            app.setFrame(sample.frame, display: false)
        }
        Self.presentation.hide(sample, app)
    }
}

extension DockWindowController {
    /// Card A962c. The dock window the menu's items act on (Dashboard, Find in Files, the command bar, Reset the
    /// layout): while a tour plays, the tour's, never the app's window it hides; else the key one, else the first
    /// one open.
    static var inFront: DockWindowController? {
        if let tour = TourPresenter.current { return tour.tour.window }
        return NSApp.keyWindow?.windowController as? DockWindowController
            ?? NSApp.windows.lazy.compactMap { $0.windowController as? DockWindowController }.first
    }
}

/// The target of the approval card's buttons while the tour plays.
@MainActor
final class TourAnswers: NSObject {
    private let answer: @MainActor (Bool) -> Void

    init(_ answer: @escaping @MainActor (Bool) -> Void) {
        self.answer = answer
    }

    @objc func allow(_ sender: Any?) { answer(true) }
    @objc func deny(_ sender: Any?) { answer(false) }
}
