import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

// Fix of 23 Dec 2026: a click on a workspace shows its chat, at once and once. Before, each event of the history that
// a host replays drew the window again, so the text, the dot and the button Stop walked through every turn; going back
// to a chat replayed it again; a first chat could open among the tools, under the overview; and only the workspace in
// front could be archived.

private func chatRecord(_ id: String, seq: UInt64 = 0, in workspace: String = Fixture.chatWorkspaceID) -> BNChat {
    .with {
        $0.chatID = id
        $0.workspaceID = workspace
        $0.agent = "claude"
        $0.title = id
        $0.createdMs = 1_794_493_390_000
        $0.activeMs = $0.createdMs
        $0.state = .idle
        $0.lastSeq = seq
    }
}

private let perTurn: UInt64 = 5

/// The events of one turn, the first one of a chat being 1: the agent works, says a line, and is idle again. Every
/// third turn fails.
private func turnEvents(_ turn: UInt64) -> [BNAgentEvent] {
    let id = "turn-\(turn)"
    let seq = (turn - 1) * perTurn + 1
    func event(_ offset: UInt64, _ body: BNAgentEvent.OneOf_Body) -> BNAgentEvent {
        .with {
            $0.seq = seq + offset
            $0.turnID = id
            $0.tsMs = 1_794_493_391_000 + seq + offset
            $0.body = body
        }
    }
    return [
        event(0, .sessionState(.with { $0.state = .running })),
        event(1, .turnStarted(BNTurnStarted())),
        event(2, .itemCompleted(.with {
            $0.item.itemID = "item-\(turn)"
            $0.item.kind = .assistantText
            $0.item.text = "Answer \(turn)."
        })),
        event(3, .turnCompleted(.with { $0.status = turn % 3 == 0 ? .failed : .completed })),
        event(4, .sessionState(.with { $0.state = .idle })),
    ]
}

private func reset(_ chat: BNChat) -> ChatEvent {
    .reset(chatID: chat.chatID, .with { $0.chat = chat })
}

// MARK: - The history of a chat

@MainActor @Test func fixclick_aHistoryThatReplaysDrawsNothingUntilItsEnd() async throws {
    try await withA35 { bench in
        let chat = bench.chat
        let record = chatRecord("chat-history", seq: 10 * perTurn)
        a35ChangeWork(bench) { $0.chats.append(record) }
        chat.send(ChatTabsAction.select(record.chatID))
        bench.layout()
        let hostID = try #require(chat.shown?.hostID)
        try await a35Until("the chat is behind") { chat.follows.behind.contains(ChatKey(hostID: hostID, chatID: record.chatID)) }
        chat.receive(reset(record), from: hostID)
        #expect(chat.replays(ofChat: record.chatID, onHost: hostID))

        let dot = chat.dot(of: record, onHost: hostID)
        var draws = 0
        let redraw = chat.changed
        chat.changed = {
            draws += 1
            redraw()
        }
        let events = (1...10).flatMap { turnEvents($0) }
        for event in events.dropLast() {
            chat.receive(.event(chatID: record.chatID, event), from: hostID)
            #expect(chat.dot(of: record, onHost: hostID) == dot, "the dot stays as the host says, at event \(event.seq)")
            #expect(!chat.isRetrying(record, onHost: hostID))
        }
        #expect(draws == 0, "drawn \(draws) times in the history")
        #expect(chat.slots[record.chatID]?.pane.list.isCatchingUp == true)

        chat.receive(.event(chatID: record.chatID, try #require(events.last)), from: hostID)
        chat.receive(.catchingUp(chatID: record.chatID, false), from: hostID)
        #expect((1...2).contains(draws), "drawn \(draws) times at its end")
        #expect(!chat.replays(ofChat: record.chatID, onHost: hostID))
        #expect(chat.state.entries.count >= 20 && chat.slots[record.chatID]?.pane.list.isCatchingUp == false)

        // What comes after the history is live: a turn that starts shows at once.
        chat.receive(.event(chatID: record.chatID, turnEvents(11)[0]), from: hostID)
        #expect(chat.dot(of: record, onHost: hostID) == .working)
    }
}

@MainActor @Test func fixclick_aPromptThatWaitedInTheHistoryOfAnIdleChatDoesNotShowWhileItReplays() async throws {
    try await withA35 { bench in
        let chat = bench.chat
        let record = chatRecord("chat-queue", seq: 2 * perTurn)
        a35ChangeWork(bench) { $0.chats.append(record) }
        chat.send(ChatTabsAction.select(record.chatID))
        bench.layout()
        let hostID = try #require(chat.shown?.hostID)
        try await a35Until("the chat is behind") { chat.follows.behind.contains(ChatKey(hostID: hostID, chatID: record.chatID)) }
        chat.receive(reset(record), from: hostID)
        let waits = BNAgentEvent.with {
            $0.seq = 1
            $0.prompt = .with { $0.promptID = "old"; $0.state = .accepted; $0.blocks = [.with { $0.text = "Then the docs" }] }
        }
        chat.receive(.event(chatID: record.chatID, waits), from: hostID)
        #expect(chat.state.queue.count == 1)
        // Something else draws the window in the middle of the history.
        chat.render()
        bench.layout()
        #expect(find(bench.root, ComposerID.queueRow("old")) == nil)
        // What still waits at its end is of now.
        chat.receive(.catchingUp(chatID: record.chatID, false), from: hostID)
        bench.layout()
        #expect(find(bench.root, ComposerID.queueRow("old")) != nil)
    }
}

@MainActor @Test func fixclick_theEditsOfAHistoryAskForTheDiffOnce() async throws {
    try await withA35 { bench in
        let chat = bench.chat
        let edit = BNItemCompleted.with {
            $0.item.itemID = "edit"
            $0.item.kind = .toolCall
            $0.item.toolKind = .edit
        }
        // A history that ends after its last turn, and one whose last event is the end of that turn.
        for last in [5 * perTurn, 5 * perTurn - 1] {
            let record = chatRecord("chat-edits-\(last)", seq: last)
            a35ChangeWork(bench) { $0.chats.append(record) }
            chat.send(ChatTabsAction.select(record.chatID))
            bench.layout()
            let hostID = try #require(chat.shown?.hostID)
            try await a35Until("the chat is behind") { chat.follows.behind.contains(ChatKey(hostID: hostID, chatID: record.chatID)) }
            chat.receive(reset(record), from: hostID)
            var reads = 0
            chat.turnEdited = { _, _ in reads += 1 }
            for turn in 1...5 as ClosedRange<UInt64> {
                for var event in turnEvents(turn) where event.seq <= last {
                    if case .itemCompleted? = event.body { event.body = .itemCompleted(edit) }
                    chat.receive(.event(chatID: record.chatID, event), from: hostID)
                    if event.seq < last { #expect(reads == 0, "a read inside the history, at event \(event.seq)") }
                }
            }
            chat.receive(.catchingUp(chatID: record.chatID, false), from: hostID)
            #expect(reads == 1, "the history ends at event \(last)")
        }
    }
}

// MARK: - Going back to a chat

@MainActor @Test func fixclick_theChatsLookedAtLastStayWatchedAndComeBackAsTheyAre() async throws {
    try await withA35 { bench in
        let chat = bench.chat
        chat.keepsRecent = true
        let records = (1...10).map { chatRecord("chat-\($0)") }
        a35ChangeWork(bench) { $0.chats += records }
        let hostID = try #require(chat.shown?.hostID)
        @MainActor func show(_ record: BNChat) async throws {
            chat.send(ChatTabsAction.select(record.chatID))
            bench.layout()
            try await a35Until("\(record.chatID) is watched") { await bench.host.subscribed.contains("session:\(record.chatID)") }
        }
        try await show(records[0])
        chat.receive(reset(records[0]), from: hostID)
        for event in turnEvents(1) { chat.receive(.event(chatID: records[0].chatID, event), from: hostID) }
        try await show(records[1])
        #expect(chat.slots[records[0].chatID] == nil && chat.followedChats.map(\.chatID).contains(records[0].chatID))

        // It goes on in the back, and draws nothing.
        var draws = 0
        let redraw = chat.changed
        chat.changed = {
            draws += 1
            redraw()
        }
        for event in turnEvents(2) { chat.receive(.event(chatID: records[0].chatID, event), from: hostID) }
        #expect(draws == 0, "drawn \(draws) times")

        // Back in front: all of it, with no new watch and no replay.
        try await show(records[0])
        #expect(chat.state.lastSeq == 2 * perTurn && chat.state.chat.chatID == records[0].chatID)
        #expect(chat.slots[records[0].chatID]?.pane.list.isCatchingUp == false)
        #expect(await bench.host.subscribed.count { $0 == "session:\(records[0].chatID)" } == 1)

        // The one looked at the longest ago is let go past the bound.
        for record in records.dropFirst() { try await show(record) }
        #expect(chat.followedChats.count == ChatController.recentMax)
        #expect(!chat.followedChats.map(\.chatID).contains(records[0].chatID))
        try await a35Until("the first chat is let go on its host") { await bench.host.unsubscribed.contains("session:\(records[0].chatID)") }

        // An archived workspace keeps none.
        a35ChangeWork(bench) { work in
            for index in work.workspaces.indices where work.workspaces[index].workspaceID == Fixture.chatWorkspaceID {
                work.workspaces[index].state = .archived
            }
        }
        #expect(chat.followedChats.isEmpty)
    }
}

@MainActor @Test func fixclick_withNoAppAChatThatLeavesTheFrontIsLetGoAsBefore() async throws {
    try await withA35 { bench in
        let records = [chatRecord("chat-1"), chatRecord("chat-2")]
        a35ChangeWork(bench) { $0.chats += records }
        for record in records {
            bench.chat.send(ChatTabsAction.select(record.chatID))
            bench.layout()
            try await a35Until("\(record.chatID) is watched") { await bench.host.subscribed.contains("session:\(record.chatID)") }
        }
        #expect(bench.chat.followedChats.isEmpty)
        try await a35Until("the first chat is let go") { await bench.host.unsubscribed.contains("session:chat-1") }
    }
}

// MARK: - The place of a chat in the window

/// A window with two workspaces and the layouts of `folder`, never on the screen.
@MainActor
private final class DockBench {
    let store: DockStore
    let host: DockAppHost
    let work: WorkController
    let chat: ChatController
    let review: ReviewController
    var state = WorkState()
    private let folder: URL

    static let tools = ["changes", "files", "checks", "search"]
    var dock: DockView { host.dockView }

    init(chats: [BNChat]) throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("fixclick-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        store = DockStore(directory: folder)
        host = DockAppHost(style: StyleModel(defaults: MemoryDefaults()), store: store)
        work = WorkController(shell: host)
        chat = ChatController(shell: host, defaults: MemoryDefaults())
        review = ReviewController(shell: host)
        state.organizations = [.with { $0.organizationID = "o"; $0.name = "Studio" }]
        state.projects = [.with { $0.organizationID = "o"; $0.projectID = "p"; $0.name = "Guide"; $0.kind = .folder }]
        state.workspaces = ["one", "two"].map { id in
            .with { $0.workspaceID = id; $0.projectID = "p"; $0.name = id; $0.state = .ready; $0.createdMs = 1 }
        }
        state.chats = chats
        work.hosts = { [weak self] in
            [WorkHost(chip: HostChip(id: "desk", name: "Desktop", shortName: "Desk", colorHex: ""), work: self?.state ?? WorkState())]
        }
        chat.hosts = work.hosts
        review.hosts = work.hosts
        chat.selection = { [weak self] in self?.work.selected }
        review.selection = chat.selection
        chat.changed = { [weak self] in self?.draw() }
        host.join(work: work, chat: chat, review: review, terminalView: { _ in nil }, closeTerminal: { _ in })
    }

    /// As `AppModel.render`: the chat follows the workspace, the dock both, then the chat its panes.
    func draw() {
        chat.follow()
        let model = host.model
        host.model = model
        chat.render()
        host.rootView.layoutSubtreeIfNeeded()
    }

    func show(_ workspace: String) {
        work.show(workspaceID: workspace, onHost: "desk")
        draw()
    }

    /// Saves `layout` for a workspace, as it was on `date`.
    func save(_ layout: DockLayout, for workspace: String, on date: Date) throws {
        try store.save(layout, workspace: workspace)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: store.file(workspace: workspace).path)
    }

    func stop() {
        host.controller.close()
        Theme.style = Theme.defaultStyle
        do { try FileManager.default.removeItem(at: folder) } catch { Issue.record(error) }
    }
}

@MainActor @Test func fixclick_theFirstChatTakesTheMiddleAlsoWhenAnotherTabIsOpenAmongTheTools() throws {
    let bench = try DockBench(chats: [])
    defer { bench.stop() }
    bench.show("one")
    let tools = try #require(bench.dock.model.group(holding: "changes")?.id)
    let extra = DockPanel(id: "extra", title: "Extra", view: NSView())
    bench.dock.open(extra, in: tools)
    #expect(bench.dock.model != bench.dock.standard)

    bench.state.chats = [chatRecord("chat-1", in: "one")]
    bench.draw()
    let home = try #require(bench.dock.model.group(holding: "chat:chat-1"))
    #expect(home.active == "chat:chat-1")
    #expect(!home.tabs.contains("changes") && !home.tabs.contains(DockWorkShell.panelID))
    #expect(home.tabs.contains("extra"), "what else was open stays, behind the chat")
    #expect(bench.dock.model.groups.first?.tabs == [DockWorkShell.panelID])

    // The next one joins it, and the layout stays the person's.
    bench.dock.change { $0.move("files", to: home.id, at: 0) }
    bench.state.chats.append(chatRecord("chat-2", in: "one"))
    bench.draw()
    #expect(bench.dock.model.group(holding: "chat:chat-2")?.id == bench.dock.model.group(holding: "chat:chat-1")?.id)
    #expect(bench.dock.model.group(holding: "files")?.id == bench.dock.model.group(holding: "chat:chat-1")?.id)
}

@MainActor @Test func fixclick_aSavedLayoutWithItsChatsAmongTheToolsIsMendedOnlyWhenTheOldAppMadeIt() throws {
    let bench = try DockBench(chats: [chatRecord("chat-1", in: "one"), chatRecord("chat-2", in: "two")])
    defer { bench.stop() }
    @MainActor func broken(_ chat: String) -> DockLayout {
        .standard(left: [DockWorkShell.panelID], middle: [], right: DockBench.tools + [chat], bottom: [])
    }
    try bench.save(broken("chat:chat-1"), for: "one", on: DockAppHost.chatsHaveTheirPlace.addingTimeInterval(-60))
    try bench.save(broken("chat:chat-2"), for: "two", on: DockAppHost.chatsHaveTheirPlace.addingTimeInterval(60))

    bench.show("one")
    #expect(bench.dock.model.group(holding: "chat:chat-1")?.tabs == ["chat:chat-1"], "in the middle, alone")
    bench.show("two")
    #expect(bench.dock.model.group(holding: "chat:chat-2")?.tabs.contains("changes") == true, "the person put it there")
}

@MainActor @Test func fixclick_aLayoutWithNoTabOfAChatOpensItInTheMiddleAndNotOverTheWorkspaces() throws {
    let bench = try DockBench(chats: [chatRecord("chat-1", in: "one")])
    defer { bench.stop() }
    try bench.store.save(.standard(left: [DockWorkShell.panelID], middle: [], right: DockBench.tools, bottom: []), workspace: "one")
    bench.show("one")
    #expect(bench.dock.model.group(holding: "chat:chat-1")?.tabs == ["chat:chat-1"])
    #expect(bench.dock.model.groups.first?.tabs == [DockWorkShell.panelID])
}

@MainActor @Test func fixclick_aClosedChatComesBackWhenItIsPickedAgain() throws {
    let bench = try DockBench(chats: [chatRecord("chat-1", in: "one")])
    defer { bench.stop() }
    bench.show("one")
    #expect(bench.dock.model.group(holding: "chat:chat-1") != nil)
    bench.dock.change { $0.close("chat:chat-1") }
    bench.draw()
    #expect(bench.dock.model.group(holding: "chat:chat-1") == nil, "a closed tab stays closed by itself")

    bench.chat.pick("chat-1", inWorkspace: "one")
    #expect(bench.dock.model.group(holding: "chat:chat-1")?.active == "chat:chat-1")
}

@MainActor @Test func fixclick_theOverviewLeavesAGroupThatHoldsWork() {
    func group(_ tabs: [String]) -> DockGroup { DockGroup(id: "g1", tabs: tabs, active: tabs[0]) }
    #expect(!DockView.holdsWork(group(DockBench.tools)))
    #expect(!DockView.holdsWork(group(DockBench.tools + ["dashboard", "project-settings"])))
    for work in ["chat:c1", "file:Sources/main.swift", "term:t1"] {
        #expect(DockView.holdsWork(group(DockBench.tools + [work])), "\(work)")
    }
}

// MARK: - What shows between the history and its first draw, and what a letter costs

@MainActor @Test func fixclick_theWordsOfAnEmptyChatDoNotShowWhileItsRowsWaitForTheNextFrame() throws {
    let list = ChatListView()
    list.frame = NSRect(x: 0, y: 0, width: 720, height: 480)
    list.layoutSubtreeIfNeeded()
    let words = try [ChatListID.emptyTitle, ChatListID.empty].map { try #require(find(list, $0)) }
    list.isCatchingUp = true
    #expect(!words.contains { !$0.isHidden })
    list.setRows(chatRows(ChatSamples.reference()), hasOlder: false)
    list.isCatchingUp = false
    #expect(!words.contains { !$0.isHidden }, "its rows are on their way")
    list.applyPending()
    #expect(!words.contains { !$0.isHidden } && list.tableView.numberOfRows > 0)

    // A chat that is empty says so when its history ends.
    let empty = ChatListView()
    empty.frame = list.frame
    let title = try #require(find(empty, ChatListID.emptyTitle))
    empty.isCatchingUp = true
    #expect(title.isHidden)
    empty.setRows([], hasOlder: false)
    empty.isCatchingUp = false
    #expect(!title.isHidden)
}

@MainActor @Test func fixclick_onlyTheCaretOfTheFileInFrontReadsTheStatusBarAgain() {
    var reads = 0
    let source = AppStatusSource(settings: StatusBarSettings(defaults: MemoryDefaults()), actions: .none) {
        reads += 1
        return AppStatusState()
    }
    let file = NSTextView(), message = NSTextView()
    source.showsCaret = { $0 === file }
    func post(_ name: Notification.Name, _ object: Any?) {
        source.perform(NSSelectorFromString("selectionMoved:"), with: Notification(name: name, object: object))
    }
    reads = 0
    for _ in 0..<5 { post(NSTextView.didChangeSelectionNotification, message) }
    #expect(reads == 0, "a letter typed in a message")
    post(NSTextView.didChangeSelectionNotification, file)
    #expect(reads == 1)
    post(Connection.roundTripChanged, nil)
    #expect(reads == 2)
}

// MARK: - The Sidebar

@MainActor
private func clickSidebar(chatID: String? = nil) -> SidebarView {
    let sidebar = SidebarView()
    sidebar.hostID = "desk"
    let rows = ["one", "two"].map { WorkspaceRow(id: $0, name: $0, branch: $0, status: .ready, detail: "", portBase: 0) }
    sidebar.sections = [OrganizationSection(id: "o", name: "Studio", projects: [ProjectSection(id: "p", name: "Guide", isGit: true, rows: rows)])]
    sidebar.selectedWorkspaceID = "one"
    sidebar.shownChatID = chatID
    sidebar.frame = NSRect(x: 0, y: 0, width: 272, height: 600)
    return sidebar
}

@MainActor @Test func fixclick_theWorkspaceInFrontClickedAgainAsksForItsChat() throws {
    let folds = SidebarFolds.current
    defer { SidebarFolds.current = folds }
    SidebarFolds.current = SidebarFolds(defaults: MemoryDefaults())
    let sidebar = clickSidebar(chatID: "chat-1")
    var asked: [String] = []
    sidebar.onChat = { asked.append("\($0) \($1)") }
    sidebar.onAction = { if case .select(let id) = $0 { asked.append(id) } }
    sidebar.layoutSubtreeIfNeeded()
    try #require(sidebar.block("r:two")).performClick(nil)
    #expect(asked == ["two"], "another workspace shows its own chat")
    try #require(sidebar.block("r:one")).performClick(nil)
    #expect(asked == ["two", "one chat-1", "one"])
}

@MainActor @Test func fixclick_theBoxOfARowArchivesThatWorkspaceAndDoesNotSelectIt() throws {
    let folds = SidebarFolds.current
    defer { SidebarFolds.current = folds }
    SidebarFolds.current = SidebarFolds(defaults: MemoryDefaults())
    let sidebar = clickSidebar()
    var archived: [String] = [], selected: [String] = []
    sidebar.archive = { id in { archived.append(id) } }
    sidebar.onAction = { if case .select(let id) = $0 { selected.append(id) } }
    sidebar.layoutSubtreeIfNeeded()
    let front = try #require(sidebar.block("r:one") as? SidebarWorkspaceRow)
    let other = try #require(sidebar.block("r:two") as? SidebarWorkspaceRow)
    let frontBox = try #require(find(front, SidebarID.rowArchive("one")) as? NSButton)
    let otherBox = try #require(find(other, SidebarID.rowArchive("two")) as? NSButton)
    #expect(!frontBox.isHidden && otherBox.isHidden, "always on the row in front, else only under the pointer")

    other.setHovered(true, animated: false)
    other.layoutSubtreeIfNeeded()
    #expect(!otherBox.isHidden && other.nameField.frame.maxX <= otherBox.frame.minX && otherBox.frame.maxX <= other.bounds.maxX)
    #expect(otherBox.accessibilityLabel() == "Archive two")
    let center = NSPoint(x: otherBox.frame.midX, y: otherBox.frame.midY)
    #expect(other.hitTest(other.convert(center, to: other.superview)) === otherBox, "the box takes its own click")
    otherBox.performClick(nil)
    #expect(archived == ["two"] && selected.isEmpty)

    // A workspace that cannot be archived now has no box.
    sidebar.archive = { _ in nil }
    sidebar.selectedWorkspaceID = "two"
    sidebar.layoutSubtreeIfNeeded()
    #expect(find(sidebar, SidebarID.rowArchive("two")) == nil)
}

@MainActor @Test func fixclick_aProjectsHeadingHasItsFaceAndItsNameStartsWhereTheNamesOfItsRowsDo() throws {
    let folds = SidebarFolds.current
    defer { SidebarFolds.current = folds }
    SidebarFolds.current = SidebarFolds(defaults: MemoryDefaults())
    let heading = SidebarHeading(key: "p:guide", title: "A project with a name that is much longer than the Sidebar is wide", count: 24, open: true)
    heading.showFace(ProjectFace.letter(of: "Guide"), id: "face")
    heading.frame = NSRect(x: 0, y: 0, width: 256, height: SidebarMetrics.headingHeight)
    heading.layoutSubtreeIfNeeded()
    let face = try #require(find(heading, "face") as? NSImageView)
    #expect(face.image != nil && !face.isHidden)
    let count = try #require(find(heading, SidebarID.groupCount("p:guide")))
    let title = try #require(heading.subviews.compactMap { $0 as? NSTextField }.first { $0 !== count })
    #expect(count.frame.maxX < heading.bounds.maxX && title.frame.maxX <= count.frame.minX, "a long name leaves its count on the row")

    let sidebar = clickSidebar()
    sidebar.layoutSubtreeIfNeeded()
    let row = try #require(sidebar.block("r:one") as? SidebarWorkspaceRow)
    #expect(title.frame.minX == row.nameField.frame.minX)
}

/// A black disc on a clear background, as the mark of a project often is.
private let blackDisc = Data(
    ##"<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32" viewBox="0 0 32 32"><circle cx="16" cy="16" r="9" fill="#000"/></svg>"##.utf8)

@MainActor @Test func fixclick_aDarkMarkWithNoBackgroundIsOnAWhiteTileInADarkTheme() throws {
    let theme = Theme.style
    defer { Theme.style = theme }
    Theme.style = Theme.defaultStyle
    /// The color at the middle of the left edge, where only a tile or a full picture draws.
    func edge(_ data: Data) throws -> NSColor {
        let png = try #require(ProjectIconRender.png(from: data))
        let tiff = try #require(ProjectIconRender.image(of: .image(png), side: 40).tiffRepresentation)
        let rep = try #require(NSBitmapImageRep(data: tiff))
        return try #require(rep.colorAt(x: 1, y: rep.pixelsHigh / 2)?.usingColorSpace(.sRGB))
    }
    let dark = try edge(blackDisc)
    #expect(dark.alphaComponent > 0.9 && dark.redComponent > 0.9 && dark.blueComponent > 0.9, "\(dark)")
    // A picture with its own background keeps it, also a black one, and a mark that shows has no tile.
    let black = try edge(iconSVG(color: "#000000"))
    #expect(black.alphaComponent > 0.9 && black.redComponent < 0.1)
    let orange = Data(String(decoding: blackDisc, as: UTF8.self).replacingOccurrences(of: "#000", with: "#e99a5c").utf8)
    #expect(try edge(orange).alphaComponent < 0.05)
}

// MARK: - Archive from the menu of a row

@MainActor @Suite(.serialized)
struct FixArchiveAnyWorkspaceTests {
    @Test func fixclick_theMenuOfARowThatIsNotInFrontArchivesThatWorkspace() async throws {
        try await a4530App { app, peer, _, _ in
            let selected = try #require(app.work.selected)
            let host = selected.hostID
            let other = try #require(app.hosts[host]?.work.workspaces.first { $0.workspaceID != selected.workspace.workspaceID })
            let dock = try #require(app.host as? DockAppHost)
            let panel = try #require(dock.workShell.view.list as? WorkPanelView)
            // The Sidebar's own menu, whatever layout another test has on at the same time.
            @MainActor func menu(_ workspace: String) throws -> NSMenu {
                let rows = SidebarGroup.entries(panel.sidebar.sections, progress: [:], projectID: nil)
                return panel.sidebar.menu(forRow: try #require(rows.first { $0.row.id == workspace }))
            }
            func archives(_ menu: NSMenu) -> [String] { menu.items.map(\.title).filter { $0.hasPrefix("Archive") } }

            // One item on each row, also on the one in front, which has its own.
            #expect(try archives(menu(selected.workspace.workspaceID)) == ["Archive…"])
            let shown = try menu(other.workspaceID)
            #expect(archives(shown) == ["Archive Workspace…"])

            await peer.set { command in
                switch command.body {
                case .previewArchive: return .archivePreview(BNArchivePreview())
                case .archiveWorkspace: return .workspace(BNWorkspace())
                default: return nil
                }
            }
            shown.performActionForItem(at: shown.indexOfItem(withTitle: "Archive Workspace…"))
            #expect(app.archive.sheet?.workspaceName == WorkspaceHeader.title(other), "the sheet names it")
            #expect(app.work.selected == selected, "the workspace in front stays in front")
            try await a35Until("the plan of that workspace") { app.archive.sheet?.plan != nil }
            app.archive.send(ArchiveSheetAction.archive(app.archive.sheet?.plan?.choices ?? []))
            try await a35Until("the archive is sent") { app.archive.sheet == nil }
            var sent: [String] = []
            for command in await peer.commands {
                if case .previewArchive(let target)? = command.body { sent.append("preview " + target.workspaceID) }
                if case .archiveWorkspace(let target)? = command.body { sent.append("archive " + target.workspaceID) }
            }
            #expect(sent == ["preview " + other.workspaceID, "archive " + other.workspaceID])

            // A workspace that moves, and a plain folder, have no such item.
            let snapshot = try #require(app.hosts[host])
            let index = try #require(snapshot.work.workspaces.firstIndex { $0.workspaceID == other.workspaceID })
            app.hosts[host]?.work.workspaces[index].state = .moving
            #expect(app.archive.opener(of: other.workspaceID, onHost: host) == nil)
            app.hosts[host] = snapshot
            app.hosts[host]?.work.projects[0].kind = .folder
            #expect(app.archive.opener(of: other.workspaceID, onHost: host) == nil)
            app.hosts[host] = snapshot
            #expect(app.archive.opener(of: "gone", onHost: host) == nil)
        }
    }

    @Test func fixclick_theNextWorkspaceComesToTheFrontWhenTheOneInFrontIsArchived() async throws {
        try await a4530App { app, peer, _, _ in
            let host = try #require(app.work.selected?.hostID)
            let rows = app.work.sections.flatMap(\.projects).flatMap(\.rows).map(\.id)
            try #require(rows.count == 2)
            await peer.set { command in
                switch command.body {
                case .previewArchive: return .archivePreview(BNArchivePreview())
                case .archiveWorkspace: return .workspace(BNWorkspace())
                default: return nil
                }
            }
            // The row below, and for the last row the one above.
            for (front, next) in [(rows[0], rows[1]), (rows[1], rows[0])] {
                app.work.show(workspaceID: front, onHost: host)
                app.archive.open()
                try await a35Until("the plan") { app.archive.sheet?.plan != nil }
                app.archive.send(ArchiveSheetAction.archive([]))
                try await a35Until("the archive is sent") { app.archive.sheet == nil }
                #expect(app.work.selected?.workspace.workspaceID == next)
            }
        }
    }
}

// MARK: - Archive with one click

/// The app with two workspaces, where a click archives; `wait` is the time of "Undo". `lost`: what git does not keep.
@MainActor
private struct OneClickBench {
    let app: AppModel
    let peer: A35Host
    let host: String
    let front: String
    let behind: String
    let panel: WorkPanelView

    init(_ app: AppModel, _ peer: A35Host, wait: Duration) throws {
        self.app = app
        self.peer = peer
        let selected = try #require(app.work.selected)
        host = selected.hostID
        front = selected.workspace.workspaceID
        behind = try #require(app.hosts[host]?.work.workspaces.first { $0.workspaceID != selected.workspace.workspaceID }).workspaceID
        panel = try #require((app.host as? DockAppHost)?.workShell.view.list as? WorkPanelView)
        app.archive.asksFirst = false
        app.archive.undoTime = wait
    }

    var rows: [String] { app.work.sections.flatMap(\.projects).flatMap(\.rows).map(\.id) }
    var archived: [String] { app.archive.rows(ofHost: host).map(\.id) }
    var bar: SidebarUndoBar { panel.sidebar.archiveUndo }

    func archive(_ workspace: String) throws {
        let open = try #require(app.archive.opener(of: workspace, onHost: host))
        open()
    }

    func sent() async -> [String] {
        await peer.commands.compactMap {
            switch $0.body {
            case .previewArchive(let look): "look \(look.workspaceID)"
            case .archiveWorkspace(let sent): "archive \(sent.workspaceID) " + sent.choices.map { "\($0.path):\($0.choice)" }.joined(separator: " ")
            case .restoreWorkspace(let back): "restore \(back.workspaceID)"
            default: nil
            }
        }
    }

    /// The host archives and says so, as an engine does before it answers.
    func hostArchives(_ workspace: String) throws {
        let index = try #require(app.hosts[host]?.work.workspaces.firstIndex { $0.workspaceID == workspace })
        app.hosts[host]?.work.workspaces[index].state = .archived
        app.hosts[host]?.work.workspaces[index].archivedMs = 5
    }
}

@MainActor private func withOneClick(
    lost: [BNLostFile] = [], wait: Duration = .seconds(60), _ test: @escaping @MainActor (OneClickBench) async throws -> Void
) async throws {
    try await a4530App(withChat: true) { app, peer, _, _ in
        await peer.set { command in
            switch command.body {
            case .previewArchive: .archivePreview(.with { $0.lost = lost })
            case .archiveWorkspace, .restoreWorkspace: .workspace(BNWorkspace())
            default: nil
            }
        }
        try await test(try OneClickBench(app, peer, wait: wait))
    }
}

@MainActor @Suite(.serialized)
struct FixArchiveOneClickTests {
    @Test func fixclick_aClickArchivesWithNoSheetAndKeepsWhatGitDoesNot() async throws {
        let lost = [lostFile(".build/", .ignored), lostFile("big.bin", .tooLarge)]
        try await withOneClick(lost: lost, wait: .milliseconds(400)) { bench in
            try bench.archive(bench.behind)
            #expect(!bench.app.archive.hasSheet, "no question")
            #expect(bench.rows == [bench.front] && bench.archived == [bench.behind], "it moves to Archived at once")
            #expect(bench.app.work.selected?.workspace.workspaceID == bench.front, "the one in front stays")
            #expect(!bench.bar.isHidden && text(bench.panel, "sidebar.archive.title") == "Archived “Summit”")
            #expect(bench.app.archive.opener(of: bench.behind, onHost: bench.host) == nil, "not twice")
            try await a35Until("the host looked") { await !bench.sent().isEmpty }
            #expect(await bench.sent() == ["look \(bench.behind)"], "the host archives nothing while Undo shows")

            try bench.hostArchives(bench.behind)
            try await a35Until("the archive is sent") { await bench.sent().count == 2 }
            #expect(await bench.sent().last == "archive \(bench.behind) .build/:keep big.bin:keep")
            #expect(bench.bar.isHidden && bench.rows == [bench.front] && bench.archived == [bench.behind])
        }
    }

    @Test func fixclick_undoOfAnArchiveSendsNothingAndBringsTheWorkspaceBackToTheFront() async throws {
        try await withOneClick { bench in
            let shown = bench.app.chat.shown
            try bench.archive(bench.front)
            #expect(bench.app.work.selected?.workspace.workspaceID == bench.behind, "the next one is in front")
            #expect(bench.rows == [bench.behind] && bench.archived == [bench.front])
            #expect(press(bench.panel, "sidebar.archive.undo"))
            #expect(bench.app.work.selected?.workspace.workspaceID == bench.front && bench.app.chat.shown == shown)
            #expect(bench.rows.count == 2 && bench.archived.isEmpty && bench.bar.isHidden)

            // The only workspace that is left leaves nothing in front, and comes back from the group "Archived" too.
            try bench.hostArchives(bench.behind)
            try bench.archive(bench.front)
            #expect(bench.app.work.selected == nil && bench.rows.isEmpty)
            bench.app.archive.send(.restore(bench.front), onHost: bench.host)
            #expect(bench.app.work.selected?.workspace.workspaceID == bench.front && bench.bar.isHidden)
            #expect(await !bench.sent().contains { $0.hasPrefix("archive") || $0.hasPrefix("restore") })
        }
    }

    @Test func fixclick_theLineOfUndoSaysWhichChatTheArchiveStops() async throws {
        try await withOneClick { bench in
            let index = try #require(bench.app.hosts[bench.host]?.work.chats.firstIndex { $0.workspaceID == bench.front })
            bench.app.hosts[bench.host]?.work.chats[index].state = .running
            try bench.archive(bench.front)
            #expect(text(bench.panel, "sidebar.archive.detail") == "Stops 1 running chat")
            bench.app.archive.undo()
            bench.app.hosts[bench.host]?.work.chats[index].state = .idle
            try bench.archive(bench.front)
            #expect(text(bench.panel, "sidebar.archive.detail") == "Restore it from Archived")
        }
    }

    @Test func fixclick_aWorkspaceThatItsHostRefusesToArchiveIsBackWithTheReason() async throws {
        try await withOneClick { bench in
            let answer = Shared("finish or abort the git operation first")
            await bench.peer.set { command in
                if case .previewArchive = command.body { return a35Error(.failedPrecondition, answer.value) }
                return nil
            }
            var said: [String] = []
            bench.app.archive.toast = { said.append($0) }
            try bench.archive(bench.front)
            try await a35Until("it is back") { bench.app.work.selected?.workspace.workspaceID == bench.front }
            #expect(said == ["“Guide” is not archived: finish or abort the git operation first."])
            #expect(bench.rows.count == 2 && bench.archived.isEmpty && bench.bar.isHidden)

            // The one refusal that says what to do; the engine has its text once.
            answer.value = ArchiveController.otherBranch
            try bench.archive(bench.behind)
            try await a35Until("it is back too") { said.count == 2 }
            #expect(said[1] == "“Summit” is not archived: its folder is on another branch. Go back to another there, then archive it.")
            let engine = try String(contentsOf: repoRoot.appendingPathComponent("engine/work/src/archive.rs"), encoding: .utf8)
            #expect(engine.components(separatedBy: "\"\(ArchiveController.otherBranch)\"").count == 2)
        }
    }

    @Test func fixclick_aFileThatComesAfterTheLookIsKeptTooAndAHostThatKeepsRefusingIsAskedThreeTimes() async throws {
        try await withOneClick(wait: .milliseconds(200)) { bench in
            let looks = Shared(0), tries = Shared(0)
            let ends = Shared(true)
            let filesChanged = ArchiveController.filesChanged
            await bench.peer.set { command in
                switch command.body {
                case .previewArchive:
                    looks.change { $0 += 1 }
                    return .archivePreview(.with { $0.lost = (1...looks.value).map { lostFile("log\($0)", .ignored) } })
                case .archiveWorkspace:
                    tries.change { $0 += 1 }
                    if ends.value, tries.value == 3 { return .workspace(BNWorkspace()) }
                    return tries.value == 1 ? a35Error(.invalidArgument, "\"log2\" has no choice") : a35Error(.failedPrecondition, filesChanged)
                default: return nil
                }
            }
            var said: [String] = []
            bench.app.archive.toast = { said.append($0) }
            try bench.archive(bench.behind)
            try await a35Until("the third try is taken") { tries.value == 3 }
            #expect(await bench.sent().last == "archive \(bench.behind) log1:keep log2:keep log3:keep")
            #expect(said.isEmpty)
            try await a35Until("the answer came") { bench.rows.count == 2 }

            ends.value = false
            tries.value = 0
            try bench.archive(bench.behind)
            try await a35Until("it gave up") { !said.isEmpty }
            #expect(tries.value == 3 && said == ["“Summit” is not archived: \(filesChanged)."])
            #expect(bench.rows.count == 2 && bench.archived.isEmpty)
        }
    }

    @Test func fixclick_aSecondArchiveAndTheEndOfTheAppSendTheOneThatWaits() async throws {
        try await withOneClick { bench in
            try bench.archive(bench.behind)
            try bench.archive(bench.front)
            #expect(text(bench.panel, "sidebar.archive.title") == "Archived “Guide”", "Undo is for the last one")
            try await a35Until("the first one is sent") { await bench.sent().contains("archive \(bench.behind) ") }
            #expect(await !bench.sent().contains("archive \(bench.front) "))
            await bench.app.archive.finish(local: nil)
            #expect(await bench.sent().contains("archive \(bench.front) "))
        }
    }

    @Test func fixclick_theAppWaitsForAnArchiveOfItsOwnEngineWhenItQuits() async throws {
        try await withOneClick { bench in
            await bench.peer.hold { if case .archiveWorkspace = $0.body { true } else { false } }
            try bench.archive(bench.behind)
            // Another host ends it by itself.
            await bench.app.archive.finish(local: nil)
            #expect(await bench.peer.heldCount == 1)
            var hasQuit = false
            let quit = Task {
                await bench.app.archive.finish(local: bench.host)
                hasQuit = true
            }
            try await Task.sleep(for: .milliseconds(1500))
            #expect(!hasQuit)
            await bench.peer.release()
            await quit.value
        }
    }

    @Test func fixclick_restoreWhileTheArchiveRunsWaitsForItsEnd() async throws {
        try await withOneClick(wait: .zero) { bench in
            await bench.peer.hold { if case .archiveWorkspace = $0.body { true } else { false } }
            try bench.archive(bench.behind)
            try await a35Until("the archive runs") { await bench.peer.heldCount == 1 }
            bench.app.archive.restore(bench.behind, onHost: bench.host)
            #expect(bench.app.archive.rows(ofHost: bench.host).first?.state == .restoring)
            await bench.peer.release()
            try await a35Until("the restore is sent") { await bench.sent().last == "restore \(bench.behind)" }
            #expect(await bench.sent().dropLast().last == "archive \(bench.behind) ")
        }
    }
}

private func lostFile(_ path: String, _ why: BNLostWhy) -> BNLostFile {
    .with {
        $0.path = path
        $0.why = why
    }
}

// MARK: - A workspace with no chat

@MainActor @Test func fixclick_aReadyWorkspaceWithNoChatHasAButtonForOne() async throws {
    try await a4530App { app, peer, _, _ in
        let selected = try #require(app.work.selected)
        await peer.set { command in
            if case .createChat(let create) = command.body { return .chat(chatRecord("first", in: create.workspaceID)) }
            return nil
        }
        let page = WorkspaceOverview(owner: try #require(app.host as? DockAppHost).controller)
        let button = try #require(find(page, WorkspaceOverview.newChatID) as? NSButton)
        button.performClick(nil)
        try await a35Until("its chat is in front") {
            app.chat.shown == ShownChat(hostID: selected.hostID, workspaceID: selected.workspace.workspaceID, chatID: "first")
        }
        page.refresh()
        #expect(find(page, WorkspaceOverview.newChatID) == nil, "a workspace with a chat has the + of its tabs")
    }
}

/// The first chat of a new workspace takes the host a moment: a button that shows for that moment only flashes.
@MainActor @Test(arguments: [false, true])
func fixclick_theButtonWaitsForTheFirstChatOfANewWorkspace(refused: Bool) async throws {
    try await a4530App { app, peer, _, _ in
        let selected = try #require(app.work.selected)
        let link = try #require(app.hosts[selected.hostID]?.connection)
        await peer.set { command in
            guard case .createChat(let create) = command.body else { return nil }
            return refused
                ? .error(.with { $0.code = .failedPrecondition; $0.message = "Agent unavailable" })
                : .chat(chatRecord(BastionID.make(), in: create.workspaceID))
        }
        await peer.hold { if case .createChat = $0.body { true } else { false } }
        let page = WorkspaceOverview(owner: try #require(app.host as? DockAppHost).controller)
        try #require(find(page, WorkspaceOverview.newChatID) != nil)

        let generation = try #require(await link.chatActionGeneration)
        app.chat.openFirstChat(in: selected, on: link, generation: generation)
        page.refresh()
        #expect(find(page, WorkspaceOverview.newChatID) == nil, "its first chat is on its way")

        try await a35Until("the host has the request") { await peer.heldCount == 1 }
        await peer.release()
        try await a35Until("the host answered") { app.chat.openingFirstChat.isEmpty }
        page.refresh()
        #expect((find(page, WorkspaceOverview.newChatID) != nil) == refused, "a refused chat can be asked for again")
    }
}

/// The button Settings stands in the foot of the list, but in the window's own view: it has to move with the foot.
@MainActor @Test func fixclick_theLineOfASetupLiftsTheFootOfTheList() async throws {
    try await a4530App { app, _, _, _ in
        let dock = try #require(app.host as? DockAppHost)
        let view = dock.workShell.view
        dock.rootView.layoutSubtreeIfNeeded()
        let whole = try #require(view.list).frame.height
        #expect(view.foot == 0)

        dock.setBar(NSView(), height: 36)
        #expect(dock.rootView.needsLayout, "the button Settings is placed again")
        dock.rootView.layoutSubtreeIfNeeded()
        #expect(view.foot > 36 && view.list?.frame.height == whole - view.foot)

        dock.setBar(nil, height: 0)
        #expect(dock.rootView.needsLayout)
        dock.rootView.layoutSubtreeIfNeeded()
        #expect(view.foot == 0 && view.list?.frame.height == whole)
    }
}

/// The archive of the workspace in front brings another chat, whose rows are there at once. Its first display frame came
/// before its first layout, and the app ended: "The value must be > 0 for row 0".
@MainActor @Test func fixclick_theRowsOfAChatWaitForItsFirstLayout() throws {
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 480), styleMask: [.titled], backing: .buffered, defer: true)
    window.isReleasedWhenClosed = false
    let list = ChatListView()
    window.contentView?.addSubview(list)
    var state = ChatState()
    for event in (1...3).flatMap(turnEvents) { ChatStore.apply(&state, event) }
    let rows = ChatRows.make(state, timeZone: .gmt, locale: Locale(identifier: "en_US"))
    try #require(!rows.isEmpty)

    list.setRows(rows, hasOlder: false)
    try #require(list.isFrameScheduled)
    _ = list.perform(NSSelectorFromString("frameTick"))
    #expect(list.tableView.numberOfRows == 0 && !list.isFrameScheduled, "no width yet")

    list.frame = NSRect(x: 0, y: 0, width: 640, height: 480)
    list.layoutSubtreeIfNeeded()
    #expect(list.isFrameScheduled, "the first width asks for the frame again")
    _ = list.perform(NSSelectorFromString("frameTick"))
    #expect(list.tableView.numberOfRows == rows.count)
}
