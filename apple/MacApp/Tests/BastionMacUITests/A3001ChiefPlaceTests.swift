import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

// Tests of card A3001 (CONTRACTS-30.md 10.2): Chief's place in the Mac app. The window is the fixture's
// (`A905Scene`), never on the screen, in the Notion layout with the Sidebar; a click is `performClick`. The host is
// the fixture's Home Mac: with Chief's sample on (`attachChiefSample`) it answers the commands of part 30 as an
// engine would, else a test plays the engine that it needs (`A3001Engine`).

/// `body` in the Notion layout, in settings and folds of their own; the app's back after.
@MainActor
private func a3001Layout<T>(_ body: () throws -> T) rethrows -> T {
    let app = AppearanceSettings.current
    let folds = SidebarFolds.current
    let settings = AppearanceSettings(defaults: MemoryDefaults())
    AppearanceSettings.current = settings
    SidebarFolds.current = SidebarFolds(defaults: MemoryDefaults())
    settings.layout = .notion
    settings.motion = .full
    defer {
        AppearanceSettings.current = app
        SidebarFolds.current = folds
    }
    return try body()
}

/// The fixture's window in Graphite, with its Sidebar.
@MainActor
private struct A3001Window {
    let scene: A905Scene
    var controller: DockWindowController { scene.controller }
    var root: DockRootView { scene.controller.root }
    let work: WorkController
    let sidebar: SidebarView
    var place: ChiefPlace { scene.controller.chief }

    init(chief: Bool = true) throws {
        scene = try A905Scene(theme: "graphite")
        work = try #require(scene.controller.work)
        sidebar = try #require(scene.controller.workShell?.view.list as? WorkPanelView).sidebar
        if chief { scene.controller.attachChiefSample() }
        layout()
    }

    func layout() {
        scene.controller.workShell?.render()
        scene.root.layoutSubtreeIfNeeded()
    }

    /// The row "Chief" of the Sidebar, clicked.
    func clickChief() {
        #expect(press(sidebar, ChiefID.row))
        layout()
    }

    /// Every command that the place sends, then sent as before.
    func recordCommands() -> A3001Sent {
        let sent = A3001Sent()
        let send = place.send
        place.send = { hostID, command, done in
            sent.commands.append(command)
            send(hostID, command, done)
        }
        return sent
    }

    var home: WorkState? { work.hosts().first { $0.chip.id == Fixture.workHostID }?.work }

    /// The tabs of the dock, by group, in the order of the tree.
    var groups: [[String]] { controller.dock.model.groups.map(\.tabs) }

    func shot(_ name: String) throws {
        try scene.png().write(to: shotsDir.appendingPathComponent(name))
    }

    /// The color of the pixel at `point` of `view` in a picture of the window.
    func color(in png: Data, of view: NSView, at point: CGPoint) throws -> NSColor {
        try #require(Snapshotter.color(in: png, at: view.convert(point, to: scene.root)))
    }

    /// The theme's text at `alpha` over the Sidebar's color.
    func wash(_ alpha: Double) -> NSColor {
        RGB.mix(Theme.style.text, Theme.style.frame, alpha).color()
    }
}

@MainActor
private final class A3001Sent {
    var commands: [BNCommand.OneOf_Body] = []

    var names: [String] {
        commands.map { command in
            switch command {
            case .openChief: "open_chief"
            case .createChat: "create_chat"
            case .setWorkspaceLevel: "set_workspace_level"
            default: "other"
            }
        }
    }
}

/// An engine of part 30 on Home Mac that has no Chief yet, whose answers wait for the test: `open_chief` makes Chief's
/// project and its workspace with no thread, `create_chat` a thread. What it made reaches the window's lists as the
/// host's events do.
@MainActor
private final class A3001Engine {
    var events: [BNHostEvent.OneOf_Event] = []
    var waiting: [(command: BNCommand.OneOf_Body, done: @MainActor (DashboardCommands.Answer) -> Void)] = []
    /// The answer of `open_chief` when it is not the home: the words of an engine that refuses it.
    var refusal: String?

    init(_ window: A3001Window) {
        let base = window.work.hosts
        let extended: @MainActor () -> [WorkHost] = { [weak self] in
            base().map { host in
                guard host.chip.id == Fixture.workHostID, let self else { return host }
                var work = host.work
                for event in self.events {
                    var message = BNHostMessage()
                    message.hostEvent.event = event
                    WorkStore.reduce(&work, message)
                }
                return WorkHost(chip: host.chip, work: work)
            }
        }
        window.work.hosts = extended
        window.controller.chat?.hosts = extended
        window.place.send = { [weak self] _, command, done in self?.waiting.append((command, done)) }
    }

    /// Answers the oldest command that waits, as the engine would.
    func answer() {
        guard !waiting.isEmpty else {
            Issue.record("no command waits")
            return
        }
        let (command, done) = waiting.removeFirst()
        switch command {
        case .openChief:
            if let refusal { return done(.failure(DashboardCommandFailure(refusal))) }
            events += [.projectUpserted(ChiefSamples.project()), .workspaceUpserted(ChiefSamples.workspace())]
            done(.success(.chief(ChiefSamples.home)))
        case .createChat(let create):
            var thread = ChiefSamples.threads()[0]
            thread.workspaceID = create.workspaceID
            thread.title = ""
            thread.state = .idle
            events.append(.chatUpserted(thread))
            done(.success(.chat(thread)))
        default:
            done(.failure(DashboardCommandFailure("unknown command")))
        }
    }
}

// MARK: - 10.2 rule 1: the row, its count, its place

@MainActor @Test func a3001_theSidebarHasTheRowChiefWithItsMarkBetweenHomeAndNeedsYou() throws {
    try a3001Layout {
        let window = try A3001Window(chief: false)
        defer { window.scene.finish() }
        let sidebar = window.sidebar
        let home = topFrame(sidebar.homeRow, in: sidebar)
        let chief = topFrame(sidebar.chiefRow, in: sidebar)
        let needsYou = topFrame(sidebar.needsYouRow, in: sidebar)
        #expect(chief.minY == home.maxY + SidebarMetrics.rowGap && needsYou.minY == chief.maxY + SidebarMetrics.rowGap)
        #expect(chief.height == SidebarMetrics.rowHeight && chief.width == home.width)
        #expect(text(sidebar, ChiefID.row) == nil || sidebar.chiefRow.accessibilityLabel() == "Chief")
        // Chief's mark in the glyph's box, in the accent.
        let mark = try #require(find(sidebar, ChiefID.rowGlyph) as? ChiefMarkView)
        #expect(mark.side == ChiefMetrics.rowGlyph && !mark.outlined)
        let png = try window.scene.png()
        let cell = ChiefMark.cellRect(0, side: mark.side)
        let inset = CGPoint(x: (mark.bounds.width - mark.side) / 2, y: (mark.bounds.height - mark.side) / 2)
        let middle = CGPoint(x: inset.x + cell.midX, y: inset.y + cell.midY)
        #expect(close(try window.color(in: png, of: mark, at: middle), Theme.style.accent.color(), tolerance: 12))
        // A host that knows no Chief: no count.
        #expect(sidebar.chiefCount == 0 && !isShown(sidebar, ChiefID.rowCount))
    }
}

@MainActor @Test func a3001_theCountOfTheRowIsTheOpenItemsAndDraftsOfChief() throws {
    try a3001Layout {
        let window = try A3001Window()
        defer { window.scene.finish() }
        let chief = try #require(window.home?.chief)
        // The sample: three open items, one draft (the held action is no draft).
        #expect(chief.items.count == 3 && chief.drafts.count == 1 && chief.actions.count == 2)
        #expect(window.sidebar.chiefCount == 4)
        #expect(text(window.sidebar, ChiefID.rowCount) == "4" && isShown(window.sidebar, ChiefID.rowCount))
        #expect(window.sidebar.chiefRow.accessibilityLabel()?.hasPrefix("Chief, 4") == true)
        // The owner answers an item and drops the draft: the count follows the store, and 0 shows no pill.
        for item in chief.items {
            var answer = BNAnswerChiefItem()
            answer.itemID = item.itemID
            answer.choiceID = item.choices.first { $0.choiceID != "wrong" && $0.choiceID != "does_not_work" }?.choiceID ?? ""
            window.controller.sendChief(.answerChiefItem(answer), toHost: Fixture.workHostID) { _ in }
        }
        var drop = BNDecideChiefAction()
        drop.actionID = ChiefSamples.draftActionID
        drop.decision = .drop
        window.controller.sendChief(.decideChiefAction(drop), toHost: Fixture.workHostID) { _ in }
        window.layout()
        #expect(window.home?.chief.count == 0)
        #expect(window.sidebar.chiefCount == 0 && !isShown(window.sidebar, ChiefID.rowCount))
    }
}

// MARK: - 10.2 rule 2: a click

@MainActor @Test func a3001_aClickWithNoHomeSendsOpenChiefOnceThenOneThreadThenShowsThePlace() throws {
    try a3001Layout {
        let window = try A3001Window(chief: false)
        defer { window.scene.finish() }
        let engine = A3001Engine(window)

        window.clickChief()
        #expect(engine.waiting.map(\.command) == [.openChief(BNOpenChief())])
        #expect(window.place.phase == .opening(hostID: Fixture.workHostID, step: .open))
        // The notice says what it waits for, the mark at work, and nothing to click.
        let notice = try #require(window.place.notice())
        #expect(notice.text == ChiefText.opening("Home Mac") && notice.working && notice.retry == nil)
        #expect(find(window.scene.root, ChiefID.place) != nil)
        // A second click while the answer is on its way sends nothing.
        window.clickChief()
        window.clickChief()
        #expect(engine.waiting.count == 1)

        engine.answer()
        window.layout()
        // Chief's workspace has no thread: one is made, once.
        try #require(engine.waiting.count == 1)
        guard case .createChat(let create) = engine.waiting[0].command else {
            Issue.record("no create_chat: \(engine.waiting.map(\.command))")
            return
        }
        #expect(create.workspaceID == ChiefSamples.workspaceID && create.agent == "claude")
        #expect(window.place.notice()?.text == ChiefText.firstThread("Home Mac"))
        window.clickChief()
        #expect(engine.waiting.count == 1)

        engine.answer()
        window.layout()
        // The place: Chief's workspace in front of the one the owner picked, which the list keeps.
        #expect(window.place.phase == .shown(hostID: Fixture.workHostID, workspaceID: ChiefSamples.workspaceID))
        #expect(window.work.selected?.workspace.workspaceID == ChiefSamples.workspaceID)
        #expect(window.work.selectedWorkspaceID == Fixture.chatWorkspaceID)
        #expect(find(window.scene.root, ChiefID.place) == nil, "no notice once the place shows")
        #expect(window.home?.chiefThreads.count == 1)
        // Clicked again in front: nothing is sent.
        window.clickChief()
        #expect(engine.waiting.isEmpty)
    }
}

@MainActor @Test func a3001_aClickWithTwoThreadsShowsThemAsTheChatTabsBesideTheSidebarWithNoDrawer() throws {
    try a3001Layout {
        let window = try A3001Window()
        defer { window.scene.finish() }
        let sent = window.recordCommands()
        let before = window.groups
        let drawers = window.controller.dock.panels.map(\.id).filter { !$0.hasPrefix("chat:") && $0 != DockWorkShell.panelID }
        #expect(drawers.contains("changes") && drawers.contains("files") && drawers.contains("checks") && drawers.contains { $0.hasPrefix("term:") })

        window.clickChief()
        // The host had no home: `open_chief` made it with its two threads, so no thread is made.
        #expect(sent.names == ["open_chief"])
        #expect(window.place.phase == .shown(hostID: Fixture.workHostID, workspaceID: ChiefSamples.workspaceID))
        // The Sidebar, then the threads as the chat tabs, oldest first; the one that worked last in front.
        let login = DockChatHost.panelID(ChiefSamples.threadID)
        let walk = DockChatHost.panelID(ChiefSamples.planThreadID)
        #expect(window.groups == [[DockWorkShell.panelID], [login, walk]])
        #expect(window.controller.dock.model.group(holding: login)?.active == login)
        #expect(window.controller.chat?.shown?.chatID == ChiefSamples.threadID)
        #expect(window.controller.dock.panel(login)?.title == "Get the login fix moving")
        // No drawer of files, changes, checks or terminal: not open, and not offered by "+" either.
        #expect(Set(window.controller.dock.panels.map(\.id)).isDisjoint(with: drawers))
        #expect(window.controller.dock.closedPanels.allSatisfy { !drawers.contains($0.id) })
        #expect(window.controller.dock.plusSource?.machines() == nil)
        // The thread's chat is drawn in its tab.
        let tab = try #require(window.controller.dock.panel(login)?.view as? DockChatView)
        #expect(tab.pane != nil && shownText(tab).contains("Two things, one in each workspace."))
        try window.shot("a3001-place-two-threads.png")

        // A workspace picked in the Sidebar: the place goes, and the workspace's tabs are back as they were.
        #expect(press(window.sidebar, SidebarID.row("ws-ide-rebuild")))
        window.layout()
        #expect(!window.place.isOn && window.work.chiefWorkspace == nil)
        #expect(window.work.selected?.workspace.workspaceID == "ws-ide-rebuild")
        #expect(window.groups == before)
        #expect(drawers.allSatisfy { window.controller.dock.panel($0) != nil })
    }
}

@MainActor @Test func a3001_plusInThePlaceMakesAThreadOnAnAgentChiefRunsOn() throws {
    try a3001Layout {
        let window = try A3001Window()
        defer { window.scene.finish() }
        window.clickChief()
        let sent = window.recordCommands()
        let dock = window.controller.dock
        let threads = try #require(dock.model.group(holding: DockChatHost.panelID(ChiefSamples.threadID)))
        let plus = try #require(dock.groupView(threads.id)).plusMenu()
        let newChat = try #require(plus.items.first { $0.identifier == DockPlusID.newChat })
        // Only the agents a thread runs on: Claude Code first, then Codex and OpenCode; no terminal.
        let agents = try #require(window.controller.chat?.agents(onHost: Fixture.workHostID))
        let runs = Set(agents.filter(ChiefPlace.runsChief).map(\.agentID))
        #expect(runs.contains("claude") && agents.contains { !ChiefPlace.runsChief($0) })
        let offered = newChat.submenu?.items.compactMap { $0.identifier?.rawValue } ?? []
        #expect(offered.first == DockPlusID.agent("claude").rawValue)
        #expect(Set(offered) == Set(runs.map { DockPlusID.agent($0).rawValue }))
        let terminal = try #require(plus.items.first { $0.identifier == DockPlusID.newTerminal })
        #expect(!terminal.isEnabled)

        // Picked: one `create_chat` in Chief's workspace, and the new thread opens in that group, in front.
        let claude = try #require(newChat.submenu?.items.first)
        let target = try #require(claude.target)
        let action = try #require(claude.action)
        _ = target.perform(action, with: claude)
        window.layout()
        guard sent.commands.count == 1, case .createChat(let create) = sent.commands[0] else {
            Issue.record("not one create_chat: \(sent.names)")
            return
        }
        #expect(create.workspaceID == ChiefSamples.workspaceID && create.agent == "claude")
        let made = DockChatHost.panelID("chat-chief-new-1")
        #expect(dock.model.group(threads.id)?.tabs.last == made && dock.model.group(threads.id)?.active == made)
        #expect(window.controller.chat?.shown?.chatID == "chat-chief-new-1")
        #expect(window.home?.chiefThreads.count == 3)
    }
}

@MainActor @Test func a3001_theHeaderSaysChiefWithTheMarkAndTheHostAndNothingOfAWorkspace() throws {
    try a3001Layout {
        let window = try A3001Window()
        defer { window.scene.finish() }
        let workspaceTitle = window.scene.window.title
        let rightShown = window.root.headerRight.map { !$0.isHidden }
        window.clickChief()
        #expect(window.root.chiefHost == "Home Mac")
        #expect(window.scene.window.title == "Chief")
        #expect(window.root.hostChip.isHidden)
        #expect(window.root.headerRight?.isHidden ?? true, "no pull request, no counts of a diff")
        #expect(window.root.detailRect == nil, "no project, no port")
        // The model of the shell: "Chief", no branch, no project.
        let selection = try #require(window.work.selected)
        let model = WorkspaceHeader.apply(to: try Fixture.shellModel(), workspace: selection.workspace, project: selection.project, hostID: selection.hostID)
        #expect(model.title == "Chief" && model.subtitle.isEmpty)
        // No stage: Chief's workspace has no progress.
        #expect(WorkspaceStages.progress(ofWorkspace: ChiefSamples.workspaceID, in: window.home) == nil)
        // The mark is drawn left of "Chief" in the accent.
        let png = try window.scene.png()
        let side = ChiefMetrics.titleMark
        let cell = ChiefMark.cellRect(0, side: side)
        let point = CGPoint(x: DockMetrics.titleLead + cell.midX, y: ((DockMetrics.titleBar - side) / 2).rounded() + cell.midY)
        #expect(close(try #require(Snapshotter.color(in: png, at: point)), Theme.style.accent.color(), tolerance: 12))

        window.place.leave()
        window.layout()
        #expect(window.root.chiefHost == nil && window.scene.window.title == workspaceTitle)
        #expect(window.root.headerRight.map { !$0.isHidden } == rightShown)
    }
}

@MainActor @Test func a3001_theRowLightsAsHomesAndTheSelectedWorkspaceIsDrawnLighter() throws {
    try a3001Layout {
        let window = try A3001Window()
        defer { window.scene.finish() }
        window.clickChief()
        #expect(window.sidebar.isChiefOn && window.sidebar.chiefRow.isActive && !window.sidebar.homeRow.isActive)
        let png = try window.scene.png()
        let chief = try #require(find(window.sidebar, ChiefID.row))
        #expect(close(try window.color(in: png, of: chief, at: CGPoint(x: 4, y: 15)), window.wash(Theme.style.pressAlpha)))
        let picked = try #require(find(window.sidebar, SidebarID.row(Fixture.chatWorkspaceID)))
        #expect(close(try window.color(in: png, of: picked, at: CGPoint(x: 4, y: 15)), window.wash(Theme.style.tintAlpha)))

        // Home takes the room of the place, by any of its ways.
        window.controller.attachDashboardSample()
        window.controller.home.toggle()
        window.layout()
        #expect(window.controller.home.isOn && !window.place.isOn && !window.sidebar.isChiefOn && !window.sidebar.chiefRow.isActive)
        // Chief's workspace waits behind Home, and the owner's comes back as Home goes.
        #expect(window.work.chiefWorkspace != nil)
        window.controller.home.toggle()
        window.layout()
        #expect(!window.controller.home.isOn && window.work.chiefWorkspace == nil && !window.place.isOn)
        #expect(window.work.selected?.workspace.workspaceID == Fixture.chatWorkspaceID)
        #expect(window.controller.dock.panel("changes") != nil)
        // Home over the place, then the row again: the place comes back in front at once.
        window.clickChief()
        window.controller.home.toggle()
        window.layout()
        #expect(window.controller.home.isOn && !window.place.isOn)
        window.clickChief()
        #expect(!window.controller.home.isOn && window.place.isOn && window.sidebar.chiefRow.isActive)
        window.controller.home.toggle()
        window.layout()
        // A thread shown by its workspace (a notification, "Next Unread") brings the place back, in place of Home.
        window.controller.chat?.show(ChiefSamples.planThreadID, inWorkspace: ChiefSamples.workspaceID)
        window.work.show(workspaceID: ChiefSamples.workspaceID, onHost: Fixture.workHostID)
        window.layout()
        #expect(window.place.isOn && !window.controller.home.isOn && window.sidebar.chiefRow.isActive)
        #expect(window.controller.chat?.shown?.chatID == ChiefSamples.planThreadID)
        #expect(window.work.selectedWorkspaceID == Fixture.chatWorkspaceID, "the workspace the owner picked is kept")
    }
}

// MARK: - 10.2 rule 3: Chief's project nowhere else

@MainActor @Test func a3001_chiefsProjectIsInNoListAndNoPickerOfAProject() throws {
    try a3001Layout {
        let window = try A3001Window()
        defer { window.scene.finish() }
        window.clickChief()
        window.place.leave()
        window.layout()
        let home = try #require(window.home)
        #expect(home.chiefProject?.projectID == ChiefSamples.projectID)
        // The list of projects and the Sidebar.
        let projects = window.work.sections.flatMap(\.projects)
        #expect(!projects.isEmpty && !projects.contains { $0.id == ChiefSamples.projectID })
        #expect(!projects.flatMap(\.rows).contains { $0.id == ChiefSamples.workspaceID })
        #expect(find(window.sidebar, SidebarID.row(ChiefSamples.workspaceID)) == nil)
        // New workspace, and the Settings' Projects page.
        #expect(!window.sidebar.newWorkspaceMenu().items.contains { $0.identifier?.rawValue == SidebarID.newWorkspaceItem(ChiefSamples.projectID) })
        #expect(!window.work.settingsProjects.contains { $0.projectID == ChiefSamples.projectID })
        // The filter of every picker (Build it, the first project of Get started, Switch workspace).
        let without = WorkController.withoutChief(home)
        #expect(!without.projects.contains { $0.chief } && !without.workspaces.contains { $0.workspaceID == ChiefSamples.workspaceID })
        #expect(without.projects.count == home.projects.count - 1 && without.workspaces.count == home.workspaces.count - 1)
        // The workspace switcher of the command bar lists every workspace but Chief's.
        window.controller.openPalette(">", animated: false)
        let switcher = try #require(window.controller.palette.commands().first { $0.id == "workspace.switch" })
        switcher.run()
        let rows = window.controller.palette.items.map(\.label)
        #expect(rows.contains("Standings tie-break") && !rows.contains("Chief"))
        window.controller.palette.close()
    }
}

// MARK: - 10.2 rule 4: the mark on a row

@MainActor @Test func a3001_aRowHasChiefsMarkFilledAtChiefSteersAndOutlinedAtChiefDrafts() throws {
    try a3001Layout {
        let window = try A3001Window()
        defer { window.scene.finish() }
        for (workspaceID, level) in [("ws-ide-rebuild", BNWorkspaceLevel.chiefSteers), ("ws-strava", .chiefDrafts)] {
            var set = BNSetWorkspaceLevel()
            set.workspaceID = workspaceID
            set.level = level
            window.controller.sendChief(.setWorkspaceLevel(set), toHost: Fixture.workHostID) { _ in }
        }
        window.layout()
        let steered = try #require(find(window.sidebar, SidebarID.row("ws-ide-rebuild")) as? SidebarWorkspaceRow)
        let drafted = try #require(find(window.sidebar, SidebarID.row("ws-strava")) as? SidebarWorkspaceRow)
        let steering = try #require(steered.chiefMark)
        let drafting = try #require(drafted.chiefMark)
        #expect(!steering.outlined && drafting.outlined)
        #expect(find(window.sidebar, ChiefID.rowMark("ws-ide-rebuild")) === steering)
        #expect(steered.accessibilityLabel()?.hasSuffix("Chief steers") == true && drafted.accessibilityLabel()?.hasSuffix("Chief drafts") == true)
        // At the end of the row, inside its padding.
        #expect(steering.frame.maxX == steered.bounds.width - SidebarMetrics.rowPaddingX)
        // "You steer": none.
        let mine = try #require(find(window.sidebar, SidebarID.row(Fixture.chatWorkspaceID)) as? SidebarWorkspaceRow)
        #expect(mine.chiefMark == nil)
        // Filled: the middle of the first square is the accent; outlined: it is the row's own ground.
        let png = try window.scene.png()
        let cell = ChiefMark.cellRect(0, side: ChiefMetrics.rowMark)
        let middle = CGPoint(x: cell.midX, y: cell.midY)
        let accent = Theme.style.accent.color()
        #expect(close(try window.color(in: png, of: steering, at: middle), accent, tolerance: 12))
        #expect(!close(try window.color(in: png, of: drafting, at: middle), accent, tolerance: 40))
        #expect(close(try window.color(in: png, of: drafting, at: CGPoint(x: cell.minX + 0.5, y: cell.midY)), accent, tolerance: 60))
        // Back to "You steer": the mark goes.
        var back = BNSetWorkspaceLevel()
        back.workspaceID = "ws-strava"
        back.level = .youSteer
        window.controller.sendChief(.setWorkspaceLevel(back), toHost: Fixture.workHostID) { _ in }
        window.layout()
        #expect((find(window.sidebar, SidebarID.row("ws-strava")) as? SidebarWorkspaceRow)?.chiefMark == nil)
        back.workspaceID = "ws-strava"
        back.level = .chiefDrafts
        window.controller.sendChief(.setWorkspaceLevel(back), toHost: Fixture.workHostID) { _ in }
        window.layout()
        let sidebar = window.sidebar
        try Snapshotter.png(of: sidebar, size: sidebar.bounds.size).write(to: shotsDir.appendingPathComponent("a3001-sidebar-chief-and-marks.png"))
    }
}

// MARK: - 10.2 rule 5: no host, an older host; a failure

@MainActor @Test func a3001_noHostTheRowIsThereAndThePlaceSaysSoInOneSentenceWithNothingToClick() throws {
    try a3001Layout {
        let window = try A3001Window(chief: false)
        defer { window.scene.finish() }
        let sent = window.recordCommands()
        window.work.hosts = { [] }
        window.controller.chat?.hosts = { [] }
        window.controller.statusBar = nil
        window.layout()
        #expect(isShown(window.sidebar, ChiefID.row))
        window.clickChief()
        #expect(window.place.phase == .noHost && sent.commands.isEmpty)
        let notice = try #require(window.place.notice())
        #expect(notice.text == ChiefText.noHost && notice.detail == nil && notice.retry == nil && !notice.working)
        #expect(notice.text.filter { $0 == "." }.count == 1)
        let stage = try #require(find(window.scene.root, ChiefID.place))
        #expect(stage.frame.minX > window.sidebar.convert(window.sidebar.bounds, to: window.scene.root).maxX)
        #expect(window.root.chiefHost == "" && window.sidebar.chiefRow.isActive)
        try window.shot("a3001-place-no-host.png")
        // Drawn: the mark and the sentence. (A picture of the stage alone puts it at the window's corner: it goes last.)
        let png = try Snapshotter.png(of: stage, size: stage.bounds.size)
        #expect(inkShare(of: png, background: Theme.style.work.color()) > 0.002)
    }
}

@MainActor @Test func a3001_aHostOlderThanPart26SaysSoAndAFailureShowsTheHostsWordsWithRetry() throws {
    try a3001Layout {
        let window = try A3001Window(chief: false)
        defer { window.scene.finish() }
        let engine = A3001Engine(window)
        engine.refusal = "the command has no body"
        window.clickChief()
        engine.answer()
        #expect(window.place.phase == .outdated(hostID: Fixture.workHostID))
        let old = try #require(window.place.notice())
        #expect(old.text == ChiefText.outdated("Home Mac") && old.retry == nil && old.detail == nil)
        try window.shot("a3001-place-older-host.png")

        // An engine that refuses: its own words, and Retry, which asks once more.
        window.place.leave()
        engine.refusal = "Add an organization first."
        window.clickChief()
        engine.answer()
        let failed = try #require(window.place.notice())
        #expect(failed.text == ChiefText.notOpened("Home Mac") && failed.detail == "Add an organization first.")
        let retry = try #require(failed.retry)
        try window.shot("a3001-place-failed.png")
        engine.refusal = nil
        retry()
        #expect(engine.waiting.map(\.command) == [.openChief(BNOpenChief())])
        engine.answer()
        engine.answer()
        window.layout()
        #expect(window.place.phase == .shown(hostID: Fixture.workHostID, workspaceID: ChiefSamples.workspaceID))
    }
}

// MARK: - 10.2 rule 1: the command bar

@MainActor @Test func a3001_theCommandBarHasChiefAndChiefNewThread() throws {
    try a3001Layout {
        let window = try A3001Window()
        defer { window.scene.finish() }
        let commands = window.controller.palette.commands()
        let chief = try #require(commands.first { $0.title == "Chief" })
        let thread = try #require(commands.first { $0.title == "Chief: New thread" })
        let sent = window.recordCommands()
        chief.run()
        window.layout()
        #expect(window.place.isOn && sent.names == ["open_chief"])
        thread.run()
        window.layout()
        #expect(sent.names == ["open_chief", "create_chat"])
        #expect(window.controller.chat?.shown?.chatID == "chat-chief-new-1")
        #expect(window.controller.dock.model.panels.contains(DockChatHost.panelID("chat-chief-new-1")))

        // From another place: the new thread is made once the place is in front.
        window.place.leave()
        window.controller.palette.commands().first { $0.title == "Chief: New thread" }?.run()
        window.layout()
        #expect(window.place.isOn && sent.names == ["open_chief", "create_chat", "create_chat"])
        #expect(window.controller.chat?.shown?.chatID == "chat-chief-new-2")
    }
}

// MARK: - The host's clock, for the ring of a held action (card A3002)

@Test func a3001_theClockOffsetOfAHostIsItsWelcomeTimeMinusThisMacs() {
    let now = Date(timeIntervalSince1970: 1_794_493_380)
    // The host is 2.5 s ahead, then 40 s behind; a host that sends no time is on this Mac's clock.
    #expect(AppModel.hostClockOffset(hostTimeMs: 1_794_493_382_500, now: now) == 2.5)
    #expect(AppModel.hostClockOffset(hostTimeMs: 1_794_493_340_000, now: now) == -40)
    #expect(AppModel.hostClockOffset(hostTimeMs: 1_794_493_380_000, now: now) == 0)
    #expect(AppModel.hostClockOffset(hostTimeMs: 0, now: now) == 0)
    // A host more than a day off, or with a time past any clock, is ignored rather than trusted.
    #expect(AppModel.hostClockOffset(hostTimeMs: 1_794_593_380_000, now: now) == 0)
    #expect(AppModel.hostClockOffset(hostTimeMs: .max, now: now) == 0)
}
