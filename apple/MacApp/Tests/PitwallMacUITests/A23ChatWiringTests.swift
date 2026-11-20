import AppKit
import Foundation
import PitwallKit
import Testing

@testable import PitwallMacUI

// Tests of card A23 (lead): the chat screen in the window. The fixture
// window of design 15 is joined to a host in memory that the test scripts,
// so each click is checked by the command that the host got. One more test
// runs against a real Local engine (`A23EngineTests.swift`).

// MARK: - A host in memory

/// A host in memory, as in the tests of card A17. It answers the
/// handshake, the pings and the `host` stream, keeps what the client sent,
/// and answers each command with what the test set for it.
private actor ScriptedHost {
    private struct Link {
        var queue: [Data?] = []
        var waiter: CheckedContinuation<Data?, Never>?
        var open = true
    }

    private var links: [Int: Link] = [:]
    private var newest = 0
    /// The names of the `session:` streams that were subscribed, in order.
    private(set) var subscribed: [String] = []
    private var handles: [UInt32: String] = [:]
    /// The names of the streams that were let go, in order.
    private(set) var unsubscribed: [String] = []
    private(set) var commands: [PWCommand] = []
    /// What the host answers to a command. `nil`: `done`.
    private var answer: @Sendable (PWCommand) -> PWCommandResult.OneOf_Result? = { _ in nil }
    /// While true, the answers of `upload_attachment` wait.
    private var holdsUploads = false
    private var heldUploads: [(link: Int, command: PWCommand)] = []

    func set(answer: @escaping @Sendable (PWCommand) -> PWCommandResult.OneOf_Result?) { self.answer = answer }

    func holdUploads() { holdsUploads = true }

    func releaseUploads() {
        holdsUploads = false
        for held in heldUploads { reply(to: held.command, on: held.link) }
        heldUploads = []
    }

    func accept() -> Int {
        newest += 1
        links[newest] = Link()
        return newest
    }

    func next(_ link: Int) async -> Data? {
        if links[link]?.queue.isEmpty == false { return links[link]?.queue.removeFirst() ?? nil }
        guard links[link]?.open == true else { return nil }
        return await withCheckedContinuation { links[link]?.waiter = $0 }
    }

    private func push(_ link: Int, _ frame: Data?) {
        if let waiter = links[link]?.waiter {
            links[link]?.waiter = nil
            waiter.resume(returning: frame)
        } else {
            links[link]?.queue.append(frame)
        }
    }

    func cut(_ link: Int) {
        guard links[link]?.open == true else { return }
        links[link]?.open = false
        push(link, nil)
    }

    private func reply(to command: PWCommand, on link: Int) {
        var reply = PWHostMessage()
        reply.commandResult.commandID = command.commandID
        reply.commandResult.result = answer(command) ?? .done(PWDone())
        if let frame = try? FrameCodec.encode(reply) { push(link, frame) }
    }

    func received(_ link: Int, _ frame: Data) throws {
        guard links[link]?.open == true else { throw TransportError.notConnected("cut") }
        guard case .message(let message)? = try? FrameCodec.decodeFromClient(frame) else { return }
        var reply = PWHostMessage()
        switch message.body {
        case .hello:
            reply.welcome.protocol = 1
        case .ping(let ping):
            reply.pong.nonce = ping.nonce
        case .subscribe(let subscribe):
            guard subscribe.stream == "host" else {
                subscribed.append(subscribe.stream)
                handles[subscribe.handle] = subscribe.stream
                return
            }
            reply.resumeReset.handle = subscribe.handle
            reply.resumeReset.reason = .snapshotOnly
            reply.resumeReset.host.seq = 0
        case .unsubscribe(let unsubscribe):
            unsubscribed.append(handles[unsubscribe.handle] ?? "handle \(unsubscribe.handle)")
            return
        case .command(let command):
            commands.append(command)
            if holdsUploads, case .uploadAttachment? = command.body {
                heldUploads.append((link, command))
                return
            }
            self.reply(to: command, on: link)
            return
        case .keyProof, .pairRequest, .pairCancel, nil:
            return
        }
        if let frame = try? FrameCodec.encode(reply) { push(link, frame) }
    }
}

private struct ScriptedDialer: TransportDialer {
    let host: ScriptedHost

    func dial() async throws -> any Transport {
        ScriptedTransport(host: host, link: await host.accept())
    }
}

private struct ScriptedTransport: Transport {
    let host: ScriptedHost
    let link: Int

    func send(_ frame: Data) async throws { try await host.received(link, frame) }
    func receive() async throws -> Data? { await host.next(link) }
    func close() async { await host.cut(link) }
}

private func until(_ what: String, _ done: @MainActor () async -> Bool) async throws {
    // The lead (18 Nov): 30 seconds, as `a35Until`: a wait of 10 ran out
    // now and then under the whole suite.
    let deadline = ContinuousClock.now + .seconds(30)
    while !(await done()) {
        guard ContinuousClock.now < deadline else {
            Issue.record("not in 30 seconds: \(what)")
            throw CancellationError()
        }
        try await Task.sleep(for: .milliseconds(5))
    }
}

/// The fixture window of design 15's sample on the dock (card A920:
/// `FixtureDock`) in a window that is never shown, joined to a scripted host.
@MainActor
private final class Bench {
    let window: FixtureDock
    let host = ScriptedHost()
    let connection: Connection
    private var reader: Task<Void, Never>?
    private let nsWindow: NSWindow

    /// The dock window's title bar and dock, where its views are.
    var root: NSView { window.root }
    var chat: ChatController { window.chat }

    init(drawer: DrawerKind? = nil, defaults: UserDefaults? = nil) async throws {
        window = try FixtureDock.chat(drawer: drawer, defaults: defaults)
        nsWindow = try #require(window.dock.window)
        connection = Connection(
            dialer: ScriptedDialer(host: host), credentials: Credentials(deviceID: "device", token: "token", build: "test"),
            timing: ConnectionTiming(pingInterval: 30, handshakeTimeout: 5, probeTimeout: 0.2, reconnectDelays: [0]))
        var ready = false
        let connection = connection
        reader = Task { @MainActor in
            for await event in connection.events {
                if case .state(.ready) = event { ready = true }
            }
        }
        await connection.start()
        try await until("the connection is ready") { ready }
        window.connect(connection)
        root.layoutSubtreeIfNeeded()
    }

    /// What a click on the tab of a chat sends (the dock's tab, and design
    /// 15's chat tab before it). True when that chat shows then.
    func select(_ chatID: String) -> Bool {
        chat.send(ChatTabsAction.select(chatID))
        root.layoutSubtreeIfNeeded()
        return chat.shown?.chatID == chatID
    }

    func stop() async {
        await connection.stop()
        reader?.cancel()
    }

    /// The commands that the host got, of one kind.
    func commands<T>(_ pick: @escaping @Sendable (PWCommand.OneOf_Body) -> T?) async -> [T] {
        await host.commands.compactMap { $0.body.flatMap(pick) }
    }

    var composerText: NSTextView? { find(root, ComposerID.text) as? NSTextView }

    /// Types into the composer, as the owner does.
    func write(_ text: String) throws {
        let view = try #require(composerText)
        view.string = text
        view.didChangeText()
        root.layoutSubtreeIfNeeded()
    }

    func key(_ code: UInt16, _ characters: String) throws -> NSEvent {
        try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: nsWindow.windowNumber, context: nil,
                characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code))
    }
}

@MainActor
private func withBench(drawer: DrawerKind? = nil, defaults: UserDefaults? = nil, _ test: @MainActor (Bench) async throws -> Void) async throws {
    let bench = try await Bench(drawer: drawer, defaults: defaults)
    do {
        try await test(bench)
    } catch {
        await bench.stop()
        throw error
    }
    await bench.stop()
}

/// The terminal under `view`.
@MainActor
private func terminalSurface(in view: NSView?) -> SwiftTermSurface? {
    guard let view else { return nil }
    return (view as? SwiftTermSurface) ?? view.subviews.lazy.compactMap(terminalSurface(in:)).first
}

// MARK: - The window of the fixture

@MainActor @Test func a23_theFixtureWindowHasTheChatTheComposerAndThreeTabs() throws {
    // Card A920: the sample on the dock; the chat fills its tab.
    let window = try FixtureDock.chat()
    let root = window.root
    let png = try Snapshotter.png(of: root, size: Theme.Metric.referenceSize)
    try png.write(to: shotsDir.appendingPathComponent("a23-chat.png"))

    // The chat fills its tab: the list from the top, the composer at the bottom.
    let tab = DockChatHost.panelID(Fixture.chatIDs[0])
    let holder = topFrame(try #require(window.dock.panelView(tab)), in: root)
    let pane = try #require(find(root, ChatShellID.pane))
    #expect(topFrame(pane, in: root) == holder)
    let table = try #require(find(pane, ChatListID.table) as? NSTableView)
    #expect(table.numberOfRows == chatRows(ChatSamples.reference()).count, "one table row for each row of the reference chat")
    let box = topFrame(try #require(find(pane, ComposerID.box)), in: root)
    #expect(abs(box.midX - holder.midX) <= 1 && box.width <= Theme.Chat.composerMaxWidth)
    #expect(abs(box.maxY - (holder.maxY - Theme.Chat.composerBottomPadding)) <= 1, "the composer is at the bottom")
    let list = topFrame(try #require(table.enclosingScrollView), in: root)
    #expect(list.minY == holder.minY && list.maxY <= box.minY, "the list ends above the composer")
    #expect(isShown(root, ChatBlockID.allow("req-1")), "the end of the chat is on the screen: the approval card")

    // The composer of the design (card A921: the web's placeholder).
    let words = shownText(find(root, ChatShellID.pane))
    for word in ["Opus 5.5", "Extra high", "Runs on Home Mac", "Ask for a change"] {
        #expect(words.contains(word), "the composer shows \(word)")
    }

    // Three tabs, in the order of their making, in one group.
    let group = try #require(window.view.model.group(holding: tab))
    #expect(group.tabs.filter { $0.hasPrefix("chat:") } == Fixture.chatIDs.map(DockChatHost.panelID))
    #expect(Fixture.chatIDs.map { window.view.panel(DockChatHost.panelID($0))?.title } == ["Tie-break rule", "Review before merge", "Tie badge copy"])
    #expect(group.active == tab && window.chat.shown?.chatID == Fixture.chatIDs[0])

    // The header: the name of the workspace, and its branch.
    #expect(window.shown.title == "Standings tie-break" && window.shown.subtitle == "bern/standings-tie-break")
    #expect(window.root.title == "Standings tie-break" && window.root.branch == "bern/standings-tie-break")

    // The marks of the agents in the list, as the reference picture has
    // them, in three groups (card A921: design 15's rail went; the dock's
    // list shows the same states, card A914).
    let workList = try #require((find(window.root, WorkShellID.panel) as? WorkPanelView)?.list)
    let marks: [[AgentDot?]] = window.work.sections.map { section in section.projects.flatMap(\.rows).map { workList.agentDots[$0.id] } }
    let reference: [[AgentDot?]] = [[.needsYou, .working, .unread, .working, .idle, .error], [.idle, .unread], [.idle, .idle, .idle]]
    #expect(marks == reference, "\(marks)")
    #expect(workList.agentDots.filter { $0.value == .working }.keys.sorted() == ["ws-ide-rebuild", "ws-strava"], "the agents at work")
    let first = try #require(window.work.sections.first?.projects.first?.rows.first)
    #expect(window.work.selectedWorkspaceID == first.id && first.name == "Standings tie-break" && workList.agentDots[first.id] == AgentDot.needsYou)

    // The terminals are not with the chats.
    #expect(window.view.model.group(holding: "term:t-tests")?.id != group.id)
    // The web's head of a tool group reaches `toolHeadInset` out of the column (A912).
    #expect(strays(pane).filter { !$0.hasPrefix("chat.toolsToggle.") }.isEmpty, "\(strays(pane))")
    #expect(inkShare(of: png, background: Theme.Color.bg) > 0.02)
}

@MainActor @Test func a23_theTerminalsAreInTheTerminalDrawer() throws {
    // Card A920: each terminal is a dock tab, beside the chat.
    let window = try FixtureDock.chat()
    let root = window.root

    // Asked for (design 15's icon bar), the terminals come forward; the chat stays.
    window.show(.terminal)
    #expect(window.view.model.group(holding: "term:t-tests")?.active == "term:t-tests")
    #expect(find(root, ChatShellID.pane) != nil, "the chat stays")
    #expect(window.view.panel("term:t-tests")?.aside == "Home Mac" && window.view.panel("term:t-zsh")?.aside == "This Mac")

    // The terminal of the selected tab shows its text.
    let surface = try #require(terminalSurface(in: window.dock.panelView("term:t-tests")))
    #expect(surface.window === window.dock.window)
    // The end of its text (design 15's tall drawer showed more of it).
    // Card A942: as the surface's grid wraps it. Its cells are as wide as the
    // pixels of the window's screen make them: the tab's 390 points hold 52
    // columns on a Retina screen, where the prompt's 51 fit on one row, and
    // 48 on a 1x one, where the prompt takes two.
    let sample = trimmed((Fixture.terminalLines["t-tests"] ?? "").replacing(/\u{1B}\[[0-9;]*m/, with: "").components(separatedBy: "\r\n"))
    #expect(surface.cols == A942Cells.columns(in: surface.frame.width, scale: A942Cells.scale(of: surface)))
    let wrapped = trimmed(A942Cells.rows(of: sample, columns: surface.cols))
    let screen = trimmed(surface.screenLines())
    #expect(
        !sample.isEmpty && screen.count > 4 && screen == Array(wrapped.suffix(screen.count)),
        "the terminal shows its text: \(surface.cols) columns in \(surface.frame.width) points, \(screen)")
    #expect(screen.last == wrapped.last)
    let png = try Snapshotter.png(of: root, size: Theme.Metric.referenceSize)
    try png.write(to: shotsDir.appendingPathComponent("a23-drawer-terminal.png"))
    let ink = try #require(inkBounds(of: try Snapshotter.png(of: surface, size: surface.frame.size)))
    #expect(ink.width > 200 && ink.height > 100, "the terminal draws its text")

    // The other tab shows the other terminal.
    window.dock.bringTabForward("term:t-zsh")
    let other = try #require(terminalSurface(in: window.dock.panelView("term:t-zsh")))
    #expect(other !== surface && other.window === window.dock.window && surface.window == nil)
    #expect(other.screenLines().contains { $0.contains("M web/lib/scoring/score-fight.ts") })
}

@MainActor @Test func a23_aWorkspaceWithNoChatKeepsItsTerminalsInTheMiddle() throws {
    // The window of part 2: its workspaces have no chat.
    let window = try FixtureDock.work(drawer: .terminal)
    let terminals = window.shown.tabs.map { "term:\($0.id)" }
    #expect(!terminals.isEmpty)
    // The terminals are in the middle: the group between the list and the tools.
    let groups = window.view.model.groups
    let middle = try #require(groups.firstIndex { group in terminals.contains { group.tabs.contains($0) } })
    #expect(groups[middle].tabs.allSatisfy(terminals.contains))
    #expect(middle > (groups.firstIndex { $0.tabs.contains(DockWorkShell.panelID) } ?? .max) && middle < (groups.firstIndex { $0.tabs.contains("changes") } ?? -1))
    #expect(find(window.root, ChatShellID.pane) == nil && !window.chat.showsChat)
    #expect(window.shown.subtitle == "fitfight · marc/caracas · port 41010")
    // Without a chat a workspace has no mark of an agent in the list (card
    // A921: the list's in place of design 15's rail).
    let list = try #require((find(window.root, WorkShellID.panel) as? WorkPanelView)?.list)
    #expect(list.agentDots["w-caracas"] == nil)
}

// MARK: - The tabs

@MainActor @Test func a23_aClickOnATabWatchesThatChatAndUnwatchesTheOther() async throws {
    try await withBench { bench in
        let ids = Fixture.chatIDs
        try await until("the chat on the screen is watched") { await bench.host.subscribed == ["session:\(ids[0])"] }

        #expect(bench.select(ids[1]))
        try await until("the second chat is watched") { await bench.host.subscribed == ["session:\(ids[0])", "session:\(ids[1])"] }
        try await until("the first chat is let go") { await bench.host.unsubscribed == ["session:\(ids[0])"] }
        #expect(bench.chat.shown?.chatID == ids[1] && bench.chat.model?.chatID == ids[1])
        bench.root.layoutSubtreeIfNeeded()
        #expect(shownText(find(bench.root, ChatShellID.pane)).contains("Review the tie-break change before I merge it."))
        #expect(!isShown(bench.root, ChatBlockID.allow("req-1")), "the approval of the first chat is gone")

        // The third chat is empty: the list says so.
        #expect(bench.select(ids[2]))
        try await until("the second chat is let go") { await bench.host.unsubscribed == ["session:\(ids[0])", "session:\(ids[1])"] }
        bench.root.layoutSubtreeIfNeeded()
        #expect(isShown(bench.root, ChatListID.empty))
        #expect(text(bench.root, ChatListID.empty) == "New chat in Standings tie-break. Ask for a change.")

        // Another workspace: its one chat shows, and the third is let go.
        bench.window.work.railClick("ws-ide-rebuild")
        try await until("the chat of the other workspace is watched") { await bench.host.subscribed.last == "session:chat-ws-ide-rebuild" }
        try await until("the third chat is let go") { await bench.host.unsubscribed.last == "session:\(ids[2])" }
        // Back: the chat that was selected there last.
        bench.window.work.railClick(Fixture.chatWorkspaceID)
        #expect(bench.chat.shown?.chatID == ids[2])
    }
}

@MainActor @Test func a23_plusMakesAChatAndADoubleClickRenamesIt() async throws {
    try await withBench { bench in
        await bench.host.set { command in
            switch command.body {
            case .createChat(let create)?:
                var chat = PWChat()
                chat.chatID = "chat-new"
                chat.workspaceID = create.workspaceID
                chat.createdMs = 9_999_999_999_999
                return .chat(chat)
            case .updateChat(let update)?:
                var chat = PWChat()
                chat.chatID = update.chatID
                chat.title = update.title
                return .chat(chat)
            default:
                return nil
            }
        }
        // What "+" sends (design 15's "+" of its chat tabs; cmd-N).
        bench.chat.send(ChatTabsAction.new)
        try await until("the new chat has a tab and is selected") { bench.chat.shown?.chatID == "chat-new" }
        let created = await bench.commands { body -> PWCreateChat? in
            if case .createChat(let create) = body { return create }
            return nil
        }
        #expect(created.count == 1 && created[0].workspaceID == Fixture.chatWorkspaceID)
        #expect(created[0].account.isEmpty && created[0].model.isEmpty && created[0].effort.isEmpty, "the defaults of the host")
        bench.root.layoutSubtreeIfNeeded()
        #expect(bench.window.view.panels.filter { $0.id.hasPrefix("chat:") }.count == 4)
        #expect(bench.window.view.panel(DockChatHost.panelID("chat-new"))?.title == "New chat")
        try await until("the new chat is watched") { await bench.host.subscribed.last == "session:chat-new" }
    }
}

// MARK: - Approvals and restore

@MainActor @Test func a23_returnWithAnEmptyComposerAllowsTheWaitingApproval() async throws {
    try await withBench { bench in
        func answers() async -> [[String]] {
            await bench.commands { body -> [String]? in
                if case .answerApproval(let answer) = body { return [answer.chatID, answer.requestID, "\(answer.decision)", answer.message] }
                return nil
            }
        }
        // With text in the composer, Return belongs to the text.
        try bench.write("wait")
        #expect(!bench.chat.handleKey(try bench.key(36, "\r")))
        #expect(!bench.chat.handleKey(try bench.key(53, "\u{1B}")))
        try bench.write("")
        // A key that is not Return or Escape, and Return with Shift, answer nothing.
        #expect(!bench.chat.handleKey(try bench.key(49, " ")))
        let shifted = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [.shift], timestamp: 0, windowNumber: 0, context: nil, characters: "\r",
                charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
        #expect(!bench.chat.handleKey(shifted))
        #expect(await answers().isEmpty)

        // Return allows the approval that waits.
        #expect(bench.chat.handleKey(try bench.key(36, "\r")))
        try await until("the host got the answer") { await answers() == [[Fixture.chatIDs[0], "req-1", "allowOnce", ""]] }
        // Escape denies it.
        #expect(bench.chat.handleKey(try bench.key(53, "\u{1B}")))
        try await until("the host got the second answer") { await answers().last == [Fixture.chatIDs[0], "req-1", "deny", ""] }
        // The buttons of the card send the same.
        #expect(press(bench.root, ChatBlockID.allow("req-1")))
        try await until("the host got the click") { await answers().count == 3 }
        #expect(await answers().last == [Fixture.chatIDs[0], "req-1", "allowOnce", ""])

        // A chat with no approval: the keys are not used.
        #expect(bench.select(Fixture.chatIDs[1]))
        #expect(!bench.chat.handleKey(try bench.key(36, "\r")))
        // Under the question of a restore, Return is not an answer either.
        #expect(bench.select(Fixture.chatIDs[0]))
        bench.chat.send(ChatListAction.restore(n: 3))
        #expect(!bench.chat.handleKey(try bench.key(36, "\r")))
        #expect(await answers().count == 3)
    }
}

@MainActor @Test func a23_restoreAsksInTheWindowAndSendsTheCheckpoint() async throws {
    try await withBench { bench in
        func restores() async -> [PWRestoreCheckpoint] {
            await bench.commands { body -> PWRestoreCheckpoint? in
                if case .restoreCheckpoint(let restore) = body { return restore }
                return nil
            }
        }
        await bench.host.set { command in
            guard case .restoreCheckpoint(let restore)? = command.body else { return nil }
            var saved = PWCheckpoint()
            saved.n = restore.n + 10
            return .checkpoint(saved)
        }
        // "Restore to here" of the second message of the owner.
        let rows = chatRows(ChatSamples.reference())
        let second = try #require(rows.compactMap { row -> UserRow? in if case .user(let user) = row { return user } else { return nil } }.last)
        let point = try #require(second.restorePoint)
        #expect(press(bench.root, ChatListID.restore(second.id)))
        bench.root.layoutSubtreeIfNeeded()

        // The question is a sheet of the app, in the middle of the window.
        #expect(bench.chat.hasSheet)
        let sheet = try #require(find(bench.root, WorkShellID.sheet))
        #expect(bench.root.subviews.last === sheet)
        #expect(
            text(bench.root, ChatShellID.restoreText)
                == "Put the files back as they were before this message? What is there now is kept as a checkpoint, so this can be undone.")
        let card = topFrame(try #require(sheet.subviews.first), in: bench.root)
        #expect(abs(card.midX - Theme.Metric.referenceSize.width / 2) <= 1 && abs(card.midY - Theme.Metric.referenceSize.height / 2) <= 1)
        #expect(text(bench.root, ChatShellID.restoreConfirm) == "Restore" && text(bench.root, ChatShellID.restoreCancel) == "Cancel")
        #expect(strays(sheet).isEmpty && cutLabels(sheet).isEmpty)
        try Snapshotter.png(of: bench.root, size: Theme.Metric.referenceSize).write(to: shotsDir.appendingPathComponent("a23-restore.png"))

        // "Cancel" sends nothing.
        #expect(press(bench.root, ChatShellID.restoreCancel))
        #expect(find(bench.root, WorkShellID.sheet) == nil && !bench.chat.hasSheet)
        try await Task.sleep(for: .milliseconds(50))
        #expect(await restores().isEmpty)

        // "Restore" sends the checkpoint of that message, for this chat.
        #expect(press(bench.root, ChatListID.restore(second.id)))
        #expect(press(bench.root, ChatShellID.restoreConfirm))
        #expect(find(bench.root, WorkShellID.sheet) == nil)
        try await until("the host got the restore") { await restores().count == 1 }
        let sent = await restores()[0]
        #expect(sent.workspaceID == Fixture.chatWorkspaceID && sent.n == point && sent.chatID == Fixture.chatIDs[0])
        #expect(find(bench.root, ChatShellID.notice)?.isHidden == true)

        // An error of the host shows as a line of the window, with its text.
        await bench.host.set { _ in
            var error = PWError()
            error.code = .failedPrecondition
            error.message = "a turn runs in this workspace"
            return .error(error)
        }
        #expect(press(bench.root, ChatListID.restore(second.id)))
        #expect(press(bench.root, ChatShellID.restoreConfirm))
        try await until("the error shows") { bench.chat.lastError != nil }
        bench.root.layoutSubtreeIfNeeded()
        #expect(isShown(bench.root, ChatShellID.notice))
        #expect(text(bench.root, ChatShellID.notice) == "The files were not restored: a turn runs in this workspace")
        let notice = topFrame(try #require(find(bench.root, ChatShellID.notice)), in: bench.root)
        let box = topFrame(try #require(find(bench.root, ComposerID.box)), in: bench.root)
        #expect(notice.maxY <= box.minY && notice.minX >= box.minX && notice.maxX <= box.maxX, "the line is just above the composer")
        try Snapshotter.png(of: bench.root, size: Theme.Metric.referenceSize).write(to: shotsDir.appendingPathComponent("a23-notice.png"))
        // Its "x" takes it away.
        #expect(press(bench.root, ChatShellID.noticeClose))
        #expect(find(bench.root, ChatShellID.notice)?.isHidden == true)
    }
}

// MARK: - The composer

@MainActor @Test func a23_theDraftSurvivesASwitchOfChat() async throws {
    let suite = "pitwall.test.a23.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let ids = Fixture.chatIDs
    try await withBench(defaults: defaults) { bench in
        try bench.write("Use the member id for the order")
        #expect(bench.select(ids[1]))
        bench.root.layoutSubtreeIfNeeded()
        #expect(bench.composerText?.string == "", "another chat, another draft")
        // The switch wrote the draft and the selected chat.
        #expect(defaults.string(forKey: "pitwall.chat.draft.\(ids[0])") == "Use the member id for the order")
        #expect(defaults.string(forKey: "pitwall.chat.selected.\(Fixture.chatWorkspaceID)") == ids[1])

        try bench.write("and the second one")
        #expect(bench.select(ids[0]))
        bench.root.layoutSubtreeIfNeeded()
        #expect(bench.composerText?.string == "Use the member id for the order")
        #expect(bench.select(ids[1]))
        #expect(bench.composerText?.string == "and the second one")

        // While the owner types, the draft is written within a second or so.
        try bench.write("and the second one, later")
        #expect(defaults.string(forKey: "pitwall.chat.draft.\(ids[1])") == "and the second one")
        try await until("the draft is written") { defaults.string(forKey: "pitwall.chat.draft.\(ids[1])") == "and the second one, later" }
    }
    // A new window finds the selected chat and its draft again.
    let again = try FixtureDock.chat(defaults: defaults)
    #expect(again.chat.shown?.chatID == ids[1])
    #expect((find(again.root, ComposerID.text) as? NSTextView)?.string == "and the second one, later")
}

@MainActor @Test func a23_aPasteOfAPNGMakesAnUploadingChipAndThePromptCarriesIt() async throws {
    try await withBench { bench in
        func uploads() async -> [PWUploadAttachment] {
            await bench.commands { body -> PWUploadAttachment? in
                if case .uploadAttachment(let part) = body { return part }
                return nil
            }
        }
        await bench.host.set { command in
            switch command.body {
            case .uploadAttachment(let part)?:
                var status = PWUploadStatus()
                status.received = part.offset + UInt64(part.data.count)
                status.complete = part.last
                if part.last { status.path = ".context/attachments/\(part.uploadID)/\(part.name)" }
                return .upload(status)
            case .sendPrompt(let send)?:
                var status = PWPromptStatus()
                status.promptID = send.promptID
                status.state = .accepted
                return .prompt(status)
            default:
                return nil
            }
        }
        await bench.host.holdUploads()

        // A picture on the pasteboard, as a screenshot copies it.
        let bitmap = try #require(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 4, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let png = try #require(bitmap.representation(using: .png, properties: [:]))
        let board = testPasteboard("a23-paste")
        board.setData(png, forType: .png)
        let composer = try #require(find(bench.root, ChatShellID.pane)?.subviews.compactMap { $0 as? ComposerView }.first)
        composer.pasteboard = board
        try #require(bench.composerText).paste(nil)
        bench.root.layoutSubtreeIfNeeded()

        // The chip is there at once, on its way.
        let chips = findAll(bench.root, prefix: "composer.attachment.")
        #expect(chips.count == 1)
        #expect(composer.model.attachments.map(\.name) == ["Pasted image.png"] && composer.model.attachments[0].isImage)
        #expect(composer.model.attachments[0].state == .uploading(0) && composer.model.attachments[0].bytes == UInt64(png.count))
        #expect(shownText(chips.first).contains("0%"))
        #expect((find(bench.root, ComposerID.send) as? NSControl)?.isEnabled == false, "nothing is sent while a file is on its way")
        try await until("the host got the file") { await uploads().count == 1 }
        let part = await uploads()[0]
        #expect(part.workspaceID == Fixture.chatWorkspaceID && part.name == "Pasted image.png" && part.mediaType == "image/png")
        #expect(part.data == png && part.last && part.totalBytes == UInt64(png.count))

        // The host has it: the chip is ready.
        await bench.host.releaseUploads()
        let path = ".context/attachments/\(part.uploadID)/Pasted image.png"
        try await until("the chip is ready") { composer.model.attachments.first?.state == .ready(path: path) }

        // A file that is too large is never read and never sent.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("pw-a23-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let large = folder.appendingPathComponent("video.mov")
        #expect(FileManager.default.createFile(atPath: large.path, contents: nil))
        let handle = try FileHandle(forWritingTo: large)
        try handle.truncate(atOffset: UInt64(Limits.attachmentMaxBytes) + 1)
        try handle.close()
        let notes = folder.appendingPathComponent("notes.txt")
        try Data("the rule\n".utf8).write(to: notes)
        bench.chat.attach(files: [large, notes])
        #expect(composer.model.attachments.map(\.name) == ["Pasted image.png", "video.mov", "notes.txt"])
        #expect(composer.model.attachments[1].state == .failed("Larger than 32 MB"))
        try await until("the small file is ready") {
            if case .ready = composer.model.attachments.last?.state { return true }
            return false
        }
        #expect(await uploads().map(\.name) == ["Pasted image.png", "notes.txt"], "the large file was not sent")
        #expect(await uploads().last?.mediaType == "text/plain")
        bench.root.layoutSubtreeIfNeeded()
        try Snapshotter.png(of: bench.root, size: Theme.Metric.referenceSize).write(to: shotsDir.appendingPathComponent("a23-attachments.png"))
        #expect((find(bench.root, ComposerID.send) as? NSControl)?.isEnabled == false, "a failed file keeps Send off")

        // Without the failed one, the prompt goes: the text, then the files in their order.
        let failed = composer.model.attachments[1].id
        #expect(press(bench.root, ComposerID.removeAttachment(failed)))
        try bench.write("Look at these")
        #expect(press(bench.root, ComposerID.send))
        try await until("the host got the prompt") {
            await bench.commands { body -> PWSendPrompt? in
                if case .sendPrompt(let send) = body { return send }
                return nil
            }.count == 1
        }
        let prompt = await bench.commands { body -> PWSendPrompt? in
            if case .sendPrompt(let send) = body { return send }
            return nil
        }[0]
        #expect(prompt.chatID == Fixture.chatIDs[0] && prompt.blocks.count == 3)
        #expect(prompt.blocks[0].text == "Look at these")
        #expect(prompt.blocks[1].attachment.path == path && prompt.blocks[1].attachment.mediaType == "image/png")
        #expect(prompt.blocks[2].attachment.path.hasSuffix("/notes.txt") && prompt.blocks[2].attachment.mediaType == "text/plain")
        // The draft and the chips are cleared.
        #expect(bench.composerText?.string == "" && composer.model.attachments.isEmpty)
        #expect(findAll(bench.root, prefix: "composer.attachment.").isEmpty)
    }
}

@MainActor @Test func a23_theControlsOfTheComposerSendTheirCommands() async throws {
    try await withBench { bench in
        let chatID = Fixture.chatIDs[0]
        bench.chat.send(ComposerAction.pickModel("sonnet"))
        bench.chat.send(ComposerAction.pickEffort("high"))
        bench.chat.send(ComposerAction.stop)
        bench.chat.send(ComposerAction.cancelQueued("prompt-9"))
        try await until("the host got the four commands") { await bench.host.commands.count == 4 }
        let updates = await bench.commands { body -> PWUpdateChat? in
            if case .updateChat(let update) = body { return update }
            return nil
        }
        #expect(updates.count == 2 && updates.allSatisfy { $0.chatID == chatID })
        #expect(updates.contains { $0.model == "sonnet" && !$0.hasEffort && !$0.hasTitle })
        #expect(updates.contains { $0.effort == "high" && !$0.hasModel && !$0.hasTitle })
        let stops = await bench.commands { body -> PWInterruptChat? in
            if case .interruptChat(let stop) = body { return stop }
            return nil
        }
        #expect(stops.count == 1 && stops[0].chatID == chatID && !stops[0].cancelQueued)
        let cancels = await bench.commands { body -> PWCancelPrompt? in
            if case .cancelPrompt(let cancel) = body { return cancel }
            return nil
        }
        #expect(cancels.count == 1 && cancels[0].chatID == chatID && cancels[0].promptID == "prompt-9")

        // The paperclip asks for files, and each one gets a chip.
        var asked = 0
        bench.chat.chooseFiles = { done in
            asked += 1
            done([])
        }
        #expect(press(bench.root, ComposerID.attach))
        #expect(asked == 1)

        // A link opens only when it is of the web or a mail address.
        var opened: [URL] = []
        bench.chat.openLink = { opened.append($0) }
        for link in ["https://example.com/a", "mailto:someone@example.com", "file:///etc/passwd", "javascript:alert(1)", "pitwall://open"] {
            bench.chat.send(ChatListAction.openLink(try #require(URL(string: link))))
        }
        #expect(opened.map(\.absoluteString) == ["https://example.com/a", "mailto:someone@example.com"])

        // A click on a tool group opens it, and the next one closes it.
        let group = try #require(chatRows(ChatSamples.reference()).compactMap { row -> ToolsRow? in if case .tools(let tools) = row { return tools } else { return nil } }.first)
        #expect(find(bench.root, ChatBlockID.toolLine(group.lines[0].id)) == nil)
        bench.chat.send(ChatListAction.toggle(group.id))
        bench.root.layoutSubtreeIfNeeded()
        #expect(find(bench.root, ChatBlockID.toolLine(group.lines[0].id)) != nil, "the group is open")
        bench.chat.send(ChatListAction.toggle(group.id))
        bench.root.layoutSubtreeIfNeeded()
        #expect(find(bench.root, ChatBlockID.toolLine(group.lines[0].id)) == nil)
    }
}

@MainActor @Test func a23_aCommandWithNoHostSaysSoAboveTheComposer() async throws {
    // The fixture alone has no host.
    let window = try FixtureDock.chat()
    let root = window.root
    #expect(press(root, ChatBlockID.allow("req-1")))
    root.layoutSubtreeIfNeeded()
    #expect(text(root, ChatShellID.notice) == "The answer was not sent: no connection to this host")
    // A prompt that could not go comes back into the box.
    let view = try #require(find(root, ComposerID.text) as? NSTextView)
    view.string = "Keep this text"
    view.didChangeText()
    #expect(press(root, ComposerID.send))
    let deadline = ContinuousClock.now + .seconds(10)
    while window.chat.lastError?.hasPrefix("The prompt was not sent") != true, ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(5))
    }
    #expect(window.chat.lastError == "The prompt was not sent: no connection to this host")
    #expect(view.string == "Keep this text")
}
