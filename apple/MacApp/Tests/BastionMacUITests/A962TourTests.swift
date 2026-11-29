import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

// Tests of card A962: the one-minute tour in the dock window, on the
// fixture's sample workspace, as the web's draft (card A950) plays it. Each
// step adds its panel where the default layout puts it and does its thing;
// the person's own Allow finishes step 1; Skip, →, ← and Esc move as the
// web's; Esc and the arrows are the command bar's while it is open; nothing
// asks for a host; the end is the dock's default layout. The travel is
// checked by state, with Reduce motion on and off. Never on the screen.

/// The fixture's dock window with a tour on it, in no time (`pace` 0) unless asked. Card A962b's tests use it too.
@MainActor
final class A962Bench {
    let scene: A905Scene
    let tour: TourController
    /// What asked for a connection to a host: there must be nothing.
    private(set) var asked: [String] = []
    /// What the chat, the review and the work said went wrong: there must be nothing.
    private(set) var notices: [String] = []

    /// `moves`: the tour's Motion (Reduce motion off when true).
    init(pace: Double = 0, theme: String = "graphite", moves: Bool = false) throws {
        // The lead's loop, and with it the watcher of the screen (card A957): no tour's window comes on it.
        keepTheMainLoop()
        scene = try A905Scene(theme: theme)
        tour = TourController(window: scene.controller, style: scene.style)
        tour.pace = pace
        tour.moves = { moves }
        tour.destination = TourText.destination(project: "fitfight", mac: "Home Mac")
        let chat = try #require(scene.controller.chat)
        chat.connection = { [weak self] id in
            self?.asked.append("chat \(id)")
            return nil
        }
        chat.notice = { [weak self] text in self?.notices.append(text) }
        scene.controller.review?.connection = { [weak self] id in
            self?.asked.append("review \(id)")
            return nil
        }
        scene.controller.search?.connection = { [weak self] id in
            self?.asked.append("search \(id)")
            return nil
        }
    }

    var dock: DockView { scene.dock }

    func finish() {
        tour.stop()
        scene.finish()
    }

    /// Waits until the step `step` is in front and done.
    func done(_ step: TourStepID) async throws {
        try await waitUntil("step \(step) done", seconds: 20) { tour.at == step && tour.status == .done }
    }

    /// The tabs of each group, in the order of the tree.
    var groups: [[String]] { dock.model.groups.map(\.tabs) }

    func rect(holding panel: String) throws -> CGRect {
        let id = try #require(dock.model.group(holding: panel)?.id)
        return try #require(dock.placement.rect(of: id))
    }

    /// A key, as the window gives it to whatever has the keyboard.
    func press(_ code: UInt16, _ characters: String) throws {
        let event = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: scene.window.windowNumber,
                context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code))
        try #require(scene.window.firstResponder).keyDown(with: event)
    }

    func right() throws { try press(124, String(UnicodeScalar(UInt16(NSRightArrowFunctionKey)).map(Character.init) ?? " ")) }
    func left() throws { try press(123, String(UnicodeScalar(UInt16(NSLeftArrowFunctionKey)).map(Character.init) ?? " ")) }
    func escape() throws { try press(53, "\u{1b}") }
}

private let chat = "chat:\(TourSample.chatID)"
private let changes = "changes"
private let tests = "term:\(TourSample.terminalID)"
private let route = "file:\(TourSample.route)"
private let fix = "file:\(TourSample.fix)"

@MainActor
@Suite(.serialized)
struct A962TourTests {
    @Test func a962_eachStepAddsItsPanelWhereTheDefaultLayoutPutsItAndDoesItsThing() async throws {
        let bench = try A962Bench()
        defer { bench.finish() }
        bench.tour.setPlaying(false)
        bench.tour.start(at: .chat)

        // 1. Approvals: the chat alone; the pointer's Allow answered it, and the agent replied.
        try await bench.done(.chat)
        #expect(bench.groups == [[chat]], "the window starts with one tab, the chat")
        #expect(bench.tour.answer?.allow == true && bench.tour.answer?.byPerson == false)
        let replied = try #require(bench.tour.states[TourSample.chatID])
        #expect(replied.approvals.isEmpty && replied.sessionState == .idle, "the approval is answered and the turn ended")
        #expect(replied.entries.contains { $0.id == "text-3" }, "the reply landed")
        #expect(!bench.tour.layer.card.isHidden && bench.tour.layer.card.step.chapter == "Approvals")

        // 2. Review: Changes at the right of the chat, as wide as the default's right column.
        bench.tour.next()
        try await bench.done(.changes)
        #expect(bench.groups == [[chat], [changes]])
        let right = try bench.rect(holding: changes)
        #expect(right.width == DockLayout.rightWidth && right.maxX == bench.dock.rootRect.maxX)
        bench.scene.root.layoutSubtreeIfNeeded()
        let diff = try #require(a962Find(bench.scene.root, ChangesID.diff))
        #expect(!diff.isHiddenOrHasHiddenAncestor, "the click opened the diff under the list")

        // 3. Machines: the terminal under Changes, as high as the default's; the command ran there.
        bench.tour.next()
        try await bench.done(.terminal)
        #expect(bench.groups == [[chat], [changes], [tests]])
        let terminal = try bench.rect(holding: tests)
        #expect(terminal.height == DockLayout.bottomHeight && terminal.minX == right.minX && terminal.minY > right.minY)

        // 4. Editor: the click on the diff's line opened the file, as a tab with the chat, in front.
        bench.tour.next()
        try await bench.done(.editor)
        let home = try #require(bench.dock.model.group(holding: chat))
        #expect(home.tabs == [chat, fix] && home.active == fix)

        // 5. Command bar: "standings" found route.ts, which took the file's place (the review shows one file).
        bench.tour.next()
        try await bench.done(.palette)
        #expect(bench.dock.model.group(holding: chat)?.tabs == [chat, route])
        #expect(!bench.scene.controller.palette.isOpen, "the bar closed on its choice")

        // 6. Layout: the dock's default layout, with the file after the chats and the chat in front.
        bench.tour.next()
        try await bench.done(.layout)
        #expect(bench.dock.model == bench.tour.endLayout(files: [route]))
        let standard = bench.dock.standard.groups.map { Set($0.tabs) }
        #expect(bench.dock.model.groups.map { Set($0.tabs).subtracting([route]) } == standard, "every group of the default, and no other")
        #expect(bench.dock.model.group(holding: chat)?.active == chat)
        #expect(bench.tour.layer.card.isEnd && bench.tour.layer.card.destination == "It starts in fitfight, on Home Mac.")
    }

    @Test func a962_thePersonsOwnAllowFinishesStepOneAndTheTourGoesOn() async throws {
        let bench = try A962Bench(pace: 0.5)
        defer { bench.finish() }
        bench.tour.start(at: .chat)
        // The card asks; before the pointer gets to it, the person clicks Allow on the card itself.
        // The card asks; before the pointer gets there, the person clicks Allow on the card itself. The tour
        // takes the card's buttons within a frame of their drawing; a person's click comes later than that.
        let id = ChatBlockID.allow(TourSample.requestID)
        var clicked = false
        try await waitUntil("a click on the card's Allow", seconds: 20) {
            bench.scene.root.layoutSubtreeIfNeeded()
            guard let allow = a962Shown(bench.scene.root, id) as? NSButton, allow.target is TourAnswers else { return false }
            #expect(bench.tour.answer == nil, "the pointer has not clicked yet")
            allow.performClick(nil)
            clicked = true
            return true
        }
        #expect(clicked)
        #expect(bench.tour.answer?.byPerson == true && bench.tour.answer?.allow == true)
        // The reply lands and the tour goes on to Review at once, with no wait on Next.
        try await waitUntil("step 2", seconds: 20) { bench.tour.at == .changes }
        #expect(bench.tour.states[TourSample.chatID]?.entries.contains { $0.id == "text-3" } == true)
        #expect(bench.notices.isEmpty, "the answer went to no host: \(bench.notices)")
    }

    @Test func a962_skipEndsItAndStartYourFirstAgentHandsTheWindowOver() async throws {
        let bench = try A962Bench()
        defer { bench.finish() }
        var ended: [TourController.Ending] = []
        bench.tour.onEnd = { ended.append($0) }
        bench.tour.setPlaying(false)
        bench.tour.start(at: .chat)
        try await bench.done(.chat)
        bench.tour.skip()
        try await bench.done(.layout)
        #expect(bench.dock.model == bench.tour.endLayout(files: [route]))
        #expect(bench.tour.layer.card.isEnd)
        let start = try #require(a962Find(bench.tour.layer.card, TourCardView.startID) as? GSButton)
        start.press()
        #expect(ended == [.startAgent])
        #expect(!bench.tour.isActive && bench.tour.layer.superview == nil && bench.tour.dim.superview == nil, "the tour's layers are gone")
        #expect(bench.dock.model == bench.tour.endLayout(files: [route]), "the layout stays the person's")
    }

    @Test func a962_arrowsAndEscapeMoveAsTheWeb() async throws {
        let bench = try A962Bench()
        defer { bench.finish() }
        bench.tour.setPlaying(false)
        bench.tour.start(at: .chat)
        try await bench.done(.chat)
        #expect(bench.scene.window.firstResponder === bench.tour.layer, "the tour has the keys")
        try bench.right()
        try await bench.done(.changes)
        try bench.right()
        try await bench.done(.terminal)
        try bench.left()
        try await bench.done(.changes)
        #expect(bench.groups == [[chat], [changes]], "the step before plays again from its start")
        try bench.escape()
        try await bench.done(.layout)
        // A skip would have put the step back to running at once: the check needs no wait.
        try bench.escape()
        #expect(bench.tour.at == .layout && bench.tour.status == .done && bench.tour.isActive, "Esc does nothing on the last step")
        try bench.left()
        try await bench.done(.palette)
    }

    @Test func a962_escapeAndTheArrowsAreTheCommandBarsWhileItIsOpen() async throws {
        let bench = try A962Bench()
        defer { bench.finish() }
        bench.tour.setPlaying(false)
        bench.tour.start(at: .changes)
        try await bench.done(.changes)
        // The person opens the bar: its field takes the keyboard.
        let commandP = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: bench.scene.window.windowNumber, context: nil,
                characters: "p", charactersIgnoringModifiers: "p", isARepeat: false, keyCode: 35))
        #expect(bench.scene.window.performKeyEquivalent(with: commandP))
        #expect(bench.scene.controller.palette.isOpen)
        try bench.right()
        try bench.left()
        #expect(bench.tour.at == .changes, "the arrows move in the bar's field")
        try bench.escape()
        #expect(!bench.scene.controller.palette.isOpen, "Esc closed the bar")
        // A skip would have put the step back to running at once: the check needs no wait.
        #expect(bench.tour.at == .changes && bench.tour.status == .done, "and only the bar")
    }

    @Test func a962_noCommandReachesAHostAndNothingIsSaved() async throws {
        let bench = try A962Bench()
        defer { bench.finish() }
        bench.tour.start(at: .chat)
        try await bench.done(.layout)
        // The sample has no connection: every look for one (a pane that would watch its chat, the review that
        // would read its files) finds none, and no command was tried, or it would have failed with a notice.
        #expect(bench.asked.allSatisfy { $0.hasSuffix(" \(Fixture.workHostID)") }, "\(bench.asked)")
        #expect(bench.notices.isEmpty, "no command was tried: \(bench.notices)")
        // Card A962d: and the sample follows no chat in the background (A966), so it looks up no other host.
        #expect(bench.scene.controller.chat?.followedChats.isEmpty == true, "no command was tried: nothing is watched")
        #expect(bench.tour.answer?.allow == true && bench.tour.answer?.byPerson == false, "the tour's Allow answered on the sample")
        #expect(bench.dock.onChange == nil, "no layout of the tour is saved anywhere")
        // The sample's chat says what the tour did: asked, answered, done.
        let work = try #require(bench.scene.controller.chat).hosts().flatMap(\.work.chats)
        let record = try #require(work.first { $0.chatID == TourSample.chatID })
        #expect(record.state == .idle && record.pendingApprovals == 0)
    }

    @Test func a962_thePanelTravelsWithMotionAndIsThereAtOnceWithReduceMotion() throws {
        let scene = try A905Scene(theme: "graphite")
        defer { scene.finish() }
        let travel = DockTravel(dock: scene.dock)
        var clock: TimeInterval = 100
        travel.now = { clock }
        scene.dock.change { $0 = TourController.layout(before: .changes) }

        // With motion: Changes comes in from past the right edge, and the chat gives way, in the dock's ease.
        travel.change(to: TourController.layout(before: .terminal), arrivingFrom: .right, moves: true)
        #expect(travel.isMoving)
        let id = try #require(scene.dock.model.group(holding: changes)?.id)
        let goal = try #require(scene.dock.placement.rect(of: id))
        let view = try #require(scene.dock.groupView(id))
        #expect(view.frame.minX >= scene.dock.bounds.maxX, "it starts outside the dock")
        clock += DockTravel.duration / 2
        travel.tick()
        #expect(view.frame.minX > goal.minX && view.frame.minX < scene.dock.bounds.maxX, "on its way")
        #expect(travel.progress > 0.5, "the ease is quick off the mark")
        clock += DockTravel.duration
        travel.tick()
        #expect(!travel.isMoving && view.frame == goal, "at its place at the end")

        // With Reduce motion: no travel, the panel is in its place at once.
        scene.dock.change { $0 = TourController.layout(before: .changes) }
        travel.change(to: TourController.layout(before: .terminal), arrivingFrom: .right, moves: false)
        #expect(!travel.isMoving)
        let again = try #require(scene.dock.model.group(holding: changes)?.id)
        #expect(scene.dock.groupView(again)?.frame == scene.dock.placement.rect(of: again))

        // The tour asks Motion: the Mac's Reduce motion turns the travel off.
        let tour = TourController(window: scene.controller, style: scene.style)
        let system = Motion.systemReduces
        defer { Motion.systemReduces = system }
        let app = AppearanceSettings.current
        defer { AppearanceSettings.current = app }
        let suite = "a962-\(UUID().uuidString)"
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        guard let defaults = UserDefaults(suiteName: suite) else {
            Issue.record("no defaults \(suite)")
            return
        }
        AppearanceSettings.current = AppearanceSettings(defaults: defaults)
        Motion.systemReduces = { true }
        #expect(!tour.moves())
        Motion.systemReduces = { false }
        #expect(tour.moves())
    }

    @Test func a962_getStartedsTourLineStartsTheTour() throws {
        let suite = "a962-gs-\(UUID().uuidString)"
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        guard let defaults = UserDefaults(suiteName: suite) else {
            Issue.record("no defaults \(suite)")
            return
        }
        let controller = GetStartedController(defaults: defaults)
        let view = controller.view
        view.show(GetStartedSample.model("done"))
        view.frame = NSRect(x: 0, y: 0, width: 1400, height: 860)
        view.layoutSubtreeIfNeeded()
        let off = try #require(a962Find(view, GetStartedID.tourStart) as? GSButton)
        #expect(off.isOff, "with no tour to play, the line says the tour comes later")
        var started = 0
        controller.onStartTour = { started += 1 }
        view.layoutSubtreeIfNeeded()
        let start = try #require(a962Find(view, GetStartedID.tourStart) as? GSButton)
        #expect(!start.isOff)
        start.press()
        #expect(started == 1)
        #expect(defaults.bool(forKey: GetStartedController.doneKey), "the setup is seen through")
    }
}

/// The view under `view` with this identifier.
@MainActor
func a962Find(_ view: NSView, _ id: String) -> NSView? {
    if view.identifier?.rawValue == id { return view }
    for child in view.subviews {
        if let found = a962Find(child, id) { return found }
    }
    return nil
}

/// The view under `view` with this identifier that is on the screen: one the person could click.
@MainActor
func a962Shown(_ view: NSView, _ id: String) -> NSView? {
    if view.identifier?.rawValue == id, !view.isHiddenOrHasHiddenAncestor, view.window != nil, !view.frame.isEmpty { return view }
    for child in view.subviews {
        if let found = a962Shown(child, id) { return found }
    }
    return nil
}
