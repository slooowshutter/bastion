import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

// Tests of card A962b: what A962's check found. The menu's keys never reach
// the real model behind the tour; the pointer's travel never leaves a step
// waiting forever; no 60 Hz timer is left; "Start your first agent" always
// does something; the real window ends the tour when it takes the keyboard,
// and takes the tour window's frame only when it was moved; the sample's
// approval answers Return and Esc; the bar the tour opened keeps the tour's
// keys; a text the person clicked into keeps the keyboard. With Reduce motion
// on and off. No window is ever shown: `TourPresenter` shows none here.

/// A host in memory for an `AppModel` (A35's scripted host), and what it got.
struct A962bDialer: TransportDialer {
    let host: A35Host

    func dial() async throws -> any Transport {
        A962bTransport(host: host, link: await host.accept())
    }
}

private struct A962bTransport: Transport {
    let host: A35Host
    let link: Int

    func send(_ frame: Data) async throws { try await host.received(link, frame) }
    func receive() async throws -> Data? { await host.next(link) }
    func close() async { await host.cut(link) }
}

private final class A962bTokens: TokenStore, @unchecked Sendable {
    func token(forHost hostID: String) throws -> String? { "token" }
    func setToken(_ token: String?, forHost hostID: String) throws {}
}

private final class A962bQuietPoster: NotificationPoster {
    var onOpen: (@MainActor (_ chatID: String, _ workspaceID: String) -> Void)?
    func requestPermission() {}
    func post(id: String, notification: ChatNotification) {}
}

/// A real `AppModel` in its dock window (never shown), on a scripted host, with the menu's items of `AppCommands`;
/// the tour's window never comes on the screen.
@MainActor
final class A962bApp {
    let host = A35Host()
    let app: AppModel
    let dock: DockAppHost
    let commands: AppCommands
    let menu = NSMenu()
    let root: URL
    let suite = "bastion.test.a962b.\(UUID().uuidString)"
    static let hostID = "rec-local"
    private let presentation = TourPresenter.presentation
    /// The tour's window came, and went, through the presentation.
    private(set) var shown = 0
    private(set) var hidden = 0

    init() throws {
        root = URL(fileURLWithPath: "/tmp/pw-a962b-\(UUID().uuidString.prefix(8))")
        dock = dockHost()
        app = AppModel(
            config: AppConfig(
                enginePath: root.appendingPathComponent("bastiond"), toolPath: root.appendingPathComponent("bastion"),
                hostsFile: root.appendingPathComponent("hosts.json"), localRoot: root),
            tokens: A962bTokens(), defaults: try #require(UserDefaults(suiteName: suite)), dock: dock)
        app.notifier = Notifier(bundleIdentifier: nil, makePoster: { A962bQuietPoster() })
        app.appIsActive = { false }
        let host = host
        app.dialer = { _ in A962bDialer(host: host) }
        commands = AppCommands(model: app, style: StyleModel(defaults: try #require(UserDefaults(suiteName: suite))))
        commands.keyWindow = { nil }
        for command in AppCommands.Command.allCases { menu.addItem(commands.item(command)) }
        TourPresenter.presentation = TourPresenter.Presentation(
            show: { [weak self] _, _ in self?.shown += 1 }, hide: { [weak self] _, _ in self?.hidden += 1 })
    }

    func connect() async throws {
        let record = HostRecord(
            id: Self.hostID, name: "This Mac", shortName: "Mac", colorHex: "#34d399", endpoint: .local(socketPath: root.appendingPathComponent("s").path),
            deviceID: "device-mac")
        try await app.addHost(record)
        try await a35Until("the host is ready") { self.app.chat.isReady(Self.hostID) }
        // Card A962d. Get started checks each agent tool of a host that comes ready, on its own: a test that reads
        // the host's commands before those went out would miss them, and its count would never add up. They are in
        // before the test goes on.
        let agents = GetStartedToolID.allCases.filter(\.isAgent).count
        try await a35Until("Get started checked the agent tools") {
            await self.host.commands.filter { if case .checkAgent? = $0.body { true } else { false } }.count == agents
        }
    }

    func stop() async {
        TourPresenter.current?.end()
        TourPresenter.presentation = presentation
        await app.stop()
        UserDefaults.standard.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
        Theme.style = Theme.defaultStyle
    }

    /// The names of the commands the host got.
    func sent() async -> [String] {
        await host.commands.map { command in
            switch command.body {
            case .openTerminal: "open_terminal"
            case .closeTerminal: "close_terminal"
            case .createChat: "create_chat"
            case nil: "none"
            default: "\(command.body.map { "\($0)" }?.prefix(24) ?? "")"
            }
        }
    }

    /// A key of the menu bar, as AppKit gives it to the menu.
    func press(_ key: String, _ flags: NSEvent.ModifierFlags = .command) throws -> Bool {
        let event = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil, characters: key,
                charactersIgnoringModifiers: key, isARepeat: false, keyCode: 0))
        return menu.performKeyEquivalent(with: event)
    }

    func item(_ command: AppCommands.Command) throws -> NSMenuItem {
        let probe = commands.item(command)
        return try #require(menu.items.first { $0.action == probe.action })
    }

    /// The workspace "w1" of the project "fitfight", ready, with `chats` in it.
    func addWorkspace(chats: [String]) async throws {
        var organization = BNOrganization()
        organization.organizationID = "o1"
        organization.name = "Fitfight"
        var project = BNProject()
        project.projectID = "p1"
        project.name = "fitfight"
        project.organizationID = "o1"
        project.kind = .git
        var workspace = BNWorkspace()
        workspace.workspaceID = "w1"
        workspace.projectID = "p1"
        workspace.name = "standings"
        workspace.branch = "marc/standings"
        workspace.state = .ready
        await host.sendHost(.organizationUpserted(organization))
        await host.sendHost(.projectUpserted(project))
        await host.sendHost(.workspaceUpserted(workspace))
        for (index, id) in chats.enumerated() {
            var chat = BNChat()
            chat.chatID = id
            chat.workspaceID = "w1"
            chat.title = "Chat \(index + 1)"
            chat.createdMs = UInt64(index + 1)
            await host.sendHost(.chatUpserted(chat))
        }
        try await a35Until("the workspace is listed") {
            self.app.work.hosts().first?.work.workspaces.contains { $0.workspaceID == "w1" } == true
                && self.app.chat.chats(ofWorkspace: "w1", onHost: Self.hostID).count == chats.count
        }
    }
}

@MainActor
func withA962bApp(_ test: @MainActor (A962bApp) async throws -> Void) async throws {
    let bench = try A962bApp()
    do {
        try await test(bench)
    } catch {
        await bench.stop()
        throw error
    }
    await bench.stop()
}

/// A key event for the window of `bench`.
@MainActor
private func a962bKey(_ bench: A962Bench, _ code: UInt16, _ characters: String) throws -> NSEvent {
    try #require(
        NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: bench.scene.window.windowNumber,
            context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code))
}

extension A962TourTests {
    // MARK: 1. The menu's keys

    @Test func a962b_theMenusKeysNeverReachTheRealModelWhileTheTourPlays() async throws {
        try await withA962bApp { bench in
            try await bench.connect()
            #expect(TourPresenter.current == nil)
            #expect(bench.commands.modelMayAct)

            // With no tour, a key of the menu reaches the model: ⌘T opens a terminal on the host.
            #expect(try bench.press("t"))
            try await a35Until("⌘T reached the host") { await bench.sent().contains("open_terminal") }
            let before = await bench.sent()
            for command in [AppCommands.Command.workspaces, .newChat, .newTerminal, .closeTerminal, .usage, .agents, .getStarted, .playTour] {
                #expect(bench.commands.validateMenuItem(try bench.item(command)), "\(command) is on without a tour")
            }

            // The tour plays in place of the window.
            bench.commands.startTour(handOff: false)
            let presenter = try #require(TourPresenter.current)
            presenter.tour.pace = 0
            #expect(bench.shown == 1)
            let layout = bench.dock.dockView.model
            let tabs = bench.app.host.model.tabs.map(\.id)
            let selected = bench.app.selectedTerminalID
            #expect(!bench.commands.modelMayAct)

            // Every item that acts on the model is off, Close Window ends the tour, the Edit menu has no target here.
            let off: [AppCommands.Command] = [
                .agents, .workspaces, .newChat, .newTerminal, .toggleTerminal, .nextUnread, .usage, .archive, .nextTerminal, .previousTerminal, .getStarted, .playTour,
            ]
            for command in off { #expect(!bench.commands.validateMenuItem(try bench.item(command)), "\(command) is off during the tour") }
            for command in [AppCommands.Command.copy, .paste, .selectAll] {
                #expect(!bench.commands.validateMenuItem(try bench.item(command)), "\(command): nothing in front takes it")
            }
            let close = try bench.item(.closeTerminal)
            #expect(bench.commands.validateMenuItem(close) && close.title == "Close Window")

            // Each key, as AppKit gives it to the menu bar, then each action as if its item were clicked: nothing moves.
            let keys: [(String, NSEvent.ModifierFlags)] = [
                ("v", .command), ("c", .command), ("a", .command), ("t", .command), ("n", .command), ("[", [.command, .shift]),
                ("]", [.command, .shift]), ("l", [.command, .shift]), ("j", .command), ("j", [.command, .shift]), ("u", [.command, .shift]),
            ]
            for (key, flags) in keys { _ = try bench.press(key, flags) }
            for command in off + [.copy, .paste, .selectAll] {
                let item = try bench.item(command)
                _ = NSApp.sendAction(try #require(item.action), to: item.target, from: item)
            }
            #expect(TourPresenter.current === presenter, "the tour still plays")
            #expect(bench.dock.dockView.model == layout, "the real window's layout did not change")
            #expect(bench.app.host.model.tabs.map(\.id) == tabs && bench.app.selectedTerminalID == selected)
            #expect(bench.app.host.shownSheet == nil, "no sheet opened on the hidden window")

            // ⌘W ends the tour: its window goes, the app's comes back.
            #expect(try bench.press("w"))
            #expect(TourPresenter.current == nil && bench.hidden == 1)
            #expect(!presenter.tour.isActive)
            #expect(bench.commands.modelMayAct && close.title == "Close Window")
            #expect(bench.commands.validateMenuItem(close) && close.title == "Close Terminal")
            // A barrier (card A962c): ⌘T now goes to the host in order after anything sent before it. Once its
            // command is in, the host's list is all that was sent: nothing during the tour.
            #expect(try bench.press("t"))
            try await a35Until("⌘T reached the host after the tour") { await bench.sent().count == before.count + 1 }
            #expect(await bench.sent() == before + ["open_terminal"], "no command reached the host during the tour")
        }
    }

    @Test func a962b_theEditMenuGoesToTheTextInFrontAndCloseWindowClosesAnotherWindow() async throws {
        try await withA962bApp { bench in
            bench.commands.startTour(handOff: false)
            let presenter = try #require(TourPresenter.current)
            presenter.tour.pace = 0
            let sample = try #require(presenter.tour.window.window)
            bench.commands.keyWindow = { sample }
            // The person types in the sample's composer: ⌘A selects its text, not the real terminal's.
            let composer = try #require(presenter.tour.window.chat?.slots[TourSample.chatID]?.pane.composerText)
            composer.string = "hello"
            composer.setSelectedRange(NSRange(location: 5, length: 0))
            #expect(sample.makeFirstResponder(composer))
            let all = try bench.item(.selectAll)
            #expect(bench.commands.validateMenuItem(all))
            #expect(try bench.press("a"))
            #expect(composer.selectedRange() == NSRange(location: 0, length: 5))
            presenter.end()

            // Another window than the app's (Settings) has the keyboard: ⌘W closes it. Card A962c: the other items
            // stay on, and bring the app's window forward before they act (a962c_).
            let other = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled, .closable], backing: .buffered, defer: true)
            other.isReleasedWhenClosed = false
            let closed = Shared(false)
            let watch = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: other, queue: nil) { _ in closed.value = true }
            defer { NotificationCenter.default.removeObserver(watch) }
            bench.commands.keyWindow = { other }
            #expect(bench.commands.modelMayAct && !bench.commands.appIsInFront)
            #expect(bench.commands.validateMenuItem(try bench.item(.newTerminal)))
            #expect(try bench.press("w"))
            #expect(closed.value, "⌘W closed the window in front")
            // The app's window in front.
            let window = try #require(bench.app.host.window)
            bench.commands.keyWindow = { window }
            #expect(bench.commands.modelMayAct && bench.commands.appIsInFront)
        }
    }

    // MARK: 2. The pointer's wait

    @Test func a962b_aPersonsAllowDuringThePointersTravelGoesToStepTwo() async throws {
        let bench = try A962Bench(pace: 0.2, moves: true)
        defer { bench.finish() }
        bench.tour.start(at: .chat)
        try await waitUntil("the pointer travels to Allow", seconds: 20) { bench.tour.layer.pointer.isTraveling }
        bench.scene.root.layoutSubtreeIfNeeded()
        let allow = try #require(a962Shown(bench.scene.root, ChatBlockID.allow(TourSample.requestID)) as? NSButton)
        #expect(allow.target is TourAnswers, "the card's Allow answers through the tour")
        allow.performClick(nil)
        #expect(bench.tour.answer?.byPerson == true && !bench.tour.layer.pointer.isShown)
        try await waitUntil("step 2", seconds: 20) { bench.tour.at == .changes }
        #expect(bench.notices.isEmpty)
    }

    @Test(arguments: [true, false])
    func a962b_aSkipDuringATravelReleasesTheTour(_ moves: Bool) async throws {
        weak var gone: TourController?
        let scene = try A905Scene(theme: "graphite")
        defer { scene.finish() }
        do {
            let tour = TourController(window: scene.controller, style: scene.style)
            tour.pace = 0.2
            tour.moves = { moves }
            gone = tour
            tour.start(at: .chat)
            if moves {
                try await waitUntil("the pointer travels", seconds: 20) { tour.layer.pointer.isTraveling }
            } else {
                try await waitUntil("the approval asks", seconds: 20) { tour.layer.pointer.isShown }
            }
            tour.skip()
            try await waitUntil("the end", seconds: 20) { tour.at == .layout && tour.status == .done }
            tour.stop()
        }
        try await waitUntil("the tour is let go", seconds: 10) { gone == nil }
        try await waitUntil("no frame timer runs", seconds: 10) { FrameTimer.running == 0 }
    }

    // MARK: 3. Timers

    @Test func a962b_twoNextsWithin260MillisecondsLeaveNoTimer() async throws {
        let bench = try A962Bench(pace: 0.05, moves: true)
        defer { bench.finish() }
        bench.tour.setPlaying(false)
        bench.tour.start(at: .changes)
        try await bench.done(.changes)
        try await waitUntil("no frame timer runs", seconds: 10) { FrameTimer.running == 0 }
        try bench.right()
        // What counts is that a frame timer of the first step still runs at
        // the second →, not how long a busy Mac took to get here.
        try await waitUntil("the step fades in", seconds: 10) { FrameTimer.running > 0 }
        #expect(FrameTimer.running > 0, "the second → comes while the first step still moves")
        try bench.right()
        try await bench.done(.editor)
        try await waitUntil("no frame timer runs", seconds: 10) { FrameTimer.running == 0 }
    }

    // MARK: 4. Start your first agent

    @Test func a962b_startYourFirstAgentAlwaysDoesSomething() async throws {
        try await withA962bApp { bench in
            // No host ready: Get started opens at its machine step.
            bench.app.startFirstAgent()
            #expect(bench.app.getStarted.model.progress.current == .machine)
            #expect(bench.dock.dockView.model.group(holding: GetStartedController.panelID)?.active == GetStartedController.panelID)

            // A workspace with no chat: a new chat is made there, whose composer takes the keyboard.
            try await bench.connect()
            try await bench.addWorkspace(chats: [])
            bench.app.work.show(workspaceID: "w1", onHost: A962bApp.hostID)
            try await a35Until("w1 is selected") { bench.app.work.selected?.workspace.workspaceID == "w1" }
            bench.app.startFirstAgent()
            try await a35Until("a chat was asked for") { await bench.sent().contains("create_chat") }
        }
    }

    @Test func a962b_startYourFirstAgentBringsTheChatsTabForwardWithTheKeyboard() async throws {
        try await withA962bApp { bench in
            try await bench.connect()
            try await bench.addWorkspace(chats: ["c1"])
            bench.app.work.show(workspaceID: "w1", onHost: A962bApp.hostID)
            try await a35Until("the chat shows") { bench.app.chat.shown?.chatID == "c1" }
            let window = try #require(bench.app.host.window)
            let chatTab = DockChatHost.panelID("c1")
            let group = try #require(bench.dock.dockView.model.group(holding: chatTab))
            // The person put another tab in front of the chat in its group, and the keyboard nowhere.
            bench.dock.dockView.register(DockPanel(id: "probe", title: "Probe", isWork: true, view: NSView()))
            bench.dock.dockView.change { $0.add("probe", to: group.id) }
            bench.dock.rootView.layoutSubtreeIfNeeded()
            window.makeFirstResponder(nil)
            #expect(bench.dock.dockView.model.group(holding: chatTab)?.active != chatTab)

            bench.app.startFirstAgent()
            bench.dock.rootView.layoutSubtreeIfNeeded()
            #expect(bench.dock.dockView.model.group(holding: chatTab)?.active == chatTab, "the chat's tab came forward")
            let composer = try #require(bench.app.chat.slots["c1"]?.pane.composerText)
            #expect(window.firstResponder === composer, "the composer has the keyboard")
        }
    }

    // MARK: 5. The real window

    @Test func a962b_theRealWindowTakingTheKeyboardEndsTheTourAndItsFrameComesBackOnlyIfMoved() async throws {
        try await withA962bApp { bench in
            let window = try #require(bench.app.host.window)
            let frame = NSRect(x: 100, y: 100, width: 1200, height: 800)
            window.setFrame(frame, display: false)

            // Not moved: the app's window keeps its frame.
            bench.commands.startTour(handOff: false)
            var presenter = try #require(TourPresenter.current)
            #expect(presenter.tour.window.window?.frame == frame, "the tour takes the window's place")
            NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: window)
            #expect(TourPresenter.current == nil && !presenter.tour.isActive, "a notification's click ended the tour")
            #expect(window.frame == frame)

            // Moved: the app's window comes back where the person put the tour's.
            bench.commands.startTour(handOff: false)
            presenter = try #require(TourPresenter.current)
            let moved = NSRect(x: 160, y: 120, width: 1100, height: 760)
            presenter.tour.window.window?.setFrame(moved, display: false)
            presenter.end()
            #expect(window.frame == moved)
            #expect(bench.hidden == 2)
        }
    }

    // MARK: 8. Keys and words

    @Test(arguments: [true, false])
    func a962b_returnAndEscapeOnTheSampleApprovalAreThePersonsAnswer(_ allow: Bool) async throws {
        let bench = try A962Bench(pace: 1)
        defer { bench.finish() }
        bench.tour.start(at: .chat)
        try await waitUntil("the tour's turn asks", seconds: 20) { bench.tour.states[TourSample.chatID]?.approvals.isEmpty == false && bench.tour.answer == nil }
        // The chat gave its composer the keyboard as it came in front: the tour took it back.
        try await waitUntil("the tour has the keys", seconds: 5) { bench.scene.window.firstResponder === bench.tour.layer }
        try bench.press(allow ? 36 : 53, allow ? "\r" : "\u{1b}")
        #expect(bench.tour.answer?.allow == allow && bench.tour.answer?.byPerson == true)
        #expect(bench.tour.at == .chat, "Esc denied: it did not skip the tour")
        if !allow {
            try await waitUntil("the card waits", seconds: 20) { bench.tour.layer.card.status == .wait }
            #expect(bench.tour.layer.card.waitText == TourText.denied, "a Deny starts nothing")
        }
        try await waitUntil("step 2", seconds: 20) { bench.tour.at == .changes }
        #expect(bench.notices.isEmpty)
    }

    @Test func a962b_inTheBarTheTourOpenedEscapeAndTheArrowsStayTheTours() async throws {
        let bench = try A962Bench(pace: 1)
        defer { bench.finish() }
        bench.tour.setPlaying(false)
        bench.tour.start(at: .palette)
        try await waitUntil("the tour opened the bar", seconds: 20) { bench.scene.controller.palette.isOpen }
        // Esc, as AppKit gives it to the app: the tour's monitor takes it before the bar's own.
        NSApp.sendEvent(try a962bKey(bench, 53, "\u{1b}"))
        #expect(bench.tour.at == .layout, "Esc skipped the tour")
        try await bench.done(.layout)
        #expect(!bench.scene.controller.palette.isOpen)
    }

    @Test func a962b_aTextThePersonClickedIntoKeepsTheKeyboard() async throws {
        let bench = try A962Bench()
        defer { bench.finish() }
        bench.tour.setPlaying(false)
        bench.tour.start(at: .chat)
        try await bench.done(.chat)
        #expect(bench.scene.window.firstResponder === bench.tour.layer)
        // The person clicks into the sample's composer.
        let composer = try #require(bench.scene.controller.chat?.slots[TourSample.chatID]?.pane.composerText)
        bench.scene.root.layoutSubtreeIfNeeded()
        // At its left: the card stands at the right of the chat.
        let point = composer.convert(CGPoint(x: min(30, composer.bounds.midX), y: composer.bounds.midY), to: nil)
        #expect(!bench.tour.layer.card.cardRect.contains(bench.tour.layer.card.convert(point, from: nil)))
        let click = try #require(
            NSEvent.mouseEvent(
                with: .leftMouseDown, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: bench.scene.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        // What the tour's monitor of the window's clicks gets (AppKit's own handling of a click would bring a window
        // off the screen in front), then the composer takes the keyboard, as under the click.
        bench.tour.noticeClick(click)
        #expect(bench.tour.clickedIn, "the tour saw the person's click")
        bench.scene.window.makeFirstResponder(composer)
        // Next, on the card: the step changes and the keyboard stays where the person put it.
        bench.tour.next()
        try await bench.done(.changes)
        #expect(bench.scene.window.firstResponder === composer)
    }
}
