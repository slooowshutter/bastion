import AppKit
import Foundation
import BastionKit
import Testing

@testable import BastionMacUI

// Tests of card A1704b (CONTRACTS-17.md 4.3 rule 3): the notice "<machine>
// does not answer" has a button "Connect again" that does what the item of
// the host chip's menu does, and says "Connecting…" while an attempt runs;
// with no chat in front (a first run) the same line shows at the top of the
// Workspaces list, and goes when the machine answers. The chat's line is
// tried on the fixture's dock window; the list's on an app joined to a
// machine in memory that refuses, holds or answers each dial as the test
// says. No window comes on the screen, and nothing reaches a real host.

// MARK: A machine in memory

/// Work Mac in memory. `refuse`: a dial fails at once, as to a Mac whose
/// engine does not listen. `hold`: a dial waits until the test changes the
/// mode (an attempt that runs). `answer`: `welcome`, an empty snapshot, and
/// `done` for each command.
private actor A1704bMachine {
    enum Mode {
        case refuse, hold, answer
    }

    private struct Link {
        var queue: [Data?] = []
        var waiter: CheckedContinuation<Data?, Never>?
        var open = true
    }

    private var mode: Mode
    private var held: [CheckedContinuation<Void, Never>] = []
    private var links: [Int: Link] = [:]
    private var newest = 0
    /// The connection attempts that reached the machine.
    private(set) var dials = 0

    init(_ mode: Mode) { self.mode = mode }

    /// The dials that wait now.
    var holding: Int { held.count }

    /// The next dials, and the ones that wait, go as `mode` says.
    func set(_ mode: Mode) {
        self.mode = mode
        let waiting = held
        held = []
        for dial in waiting { dial.resume() }
    }

    func dial() async throws -> Int {
        dials += 1
        while mode == .hold {
            await withCheckedContinuation { held.append($0) }
        }
        guard mode == .answer else { throw TransportError.notConnected("nothing listens on Work Mac") }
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

    func received(_ link: Int, _ frame: Data) throws {
        guard links[link]?.open == true else { throw TransportError.notConnected("cut") }
        guard case .message(let message)? = try? FrameCodec.decodeFromClient(frame) else { return }
        var reply = BNHostMessage()
        switch message.body {
        case .hello:
            reply.welcome.protocol = 2
            reply.welcome.hostID = "host-work"
            reply.welcome.build = "test"
            reply.welcome.os = "macos"
            reply.welcome.features = ["terminals", "workspaces"]
        case .ping(let ping):
            reply.pong.nonce = ping.nonce
        case .subscribe(let subscribe):
            guard subscribe.stream == "host" else { return }
            reply.resumeReset.handle = subscribe.handle
            reply.resumeReset.reason = .snapshotOnly
            reply.resumeReset.host.seq = 0
            reply.resumeReset.host.snapshot = BNHostSnapshot()
        case .command(let command):
            reply.commandResult.commandID = command.commandID
            reply.commandResult.result = .done(BNDone())
        default:
            return
        }
        if let frame = try? FrameCodec.encode(reply) { push(link, frame) }
    }
}

private struct A1704bDialer: TransportDialer {
    let machine: A1704bMachine
    func dial() async throws -> any Transport { A1704bTransport(machine: machine, link: try await machine.dial()) }
}

private struct A1704bTransport: Transport {
    let machine: A1704bMachine
    let link: Int
    func send(_ frame: Data) async throws { try await machine.received(link, frame) }
    func receive() async throws -> Data? { await machine.next(link) }
    func close() async { await machine.cut(link) }
}

private struct A1704bTokens: TokenStore {
    func token(forHost hostID: String) throws -> String? { "token" }
    func setToken(_ token: String?, forHost hostID: String) throws {}
}

/// Posts no notification.
private final class A1704bQuietPoster: NotificationPoster {
    var onOpen: (@MainActor (_ chatID: String, _ workspaceID: String) -> Void)?
    func requestPermission() {}
    func post(id: String, notification: ChatNotification) {}
}

/// An app on the dock with no workspace yet (a first run: no chat in front),
/// whose Work Mac is `machine`. After a failed try the next one waits 600
/// seconds: "Connect again" is the only way to try sooner.
@MainActor
private final class A1704bBench {
    static let work = "rec-work"
    let dock = dockHost()
    let app: AppModel
    let machine: A1704bMachine
    private let root = URL(fileURLWithPath: "/tmp/pw-a1704b-\(UUID().uuidString.prefix(8))")
    private let suite = "bastion.test.a1704b.\(UUID().uuidString)"

    init(_ machine: A1704bMachine) throws {
        self.machine = machine
        app = AppModel(
            config: AppConfig(
                enginePath: root.appendingPathComponent("bastiond"), toolPath: root.appendingPathComponent("bastion"),
                hostsFile: root.appendingPathComponent("hosts.json"), localRoot: root),
            tokens: A1704bTokens(), defaults: try #require(UserDefaults(suiteName: suite)), dock: dock)
        app.notifier = Notifier(bundleIdentifier: nil, makePoster: { A1704bQuietPoster() })
        app.appIsActive = { false }
        app.unreachableNoticeAfter = 0.2
        app.makeConnection = { record in
            Connection(
                dialer: A1704bDialer(machine: machine), credentials: Credentials(deviceID: record.deviceID, token: "token", build: "test"),
                timing: ConnectionTiming(pingInterval: 30, handshakeTimeout: 5, probeTimeout: 0.2, reconnectDelays: [0, 600]))
        }
    }

    func addWorkMac() async throws {
        try await app.addHost(
            HostRecord(
                id: Self.work, name: "Work Mac", shortName: "Work", colorHex: "#f59e0b",
                endpoint: .webSocket(url: try #require(URL(string: "ws://100.64.0.9:7433/v1/socket"))), deviceID: "device-a1704b"))
    }

    /// The list of the tab Workspaces.
    var list: WorkspaceListView? { (dock.workShell.view.list as? WorkPanelView)?.list }

    func state() -> ConnectionState? {
        app.tabInputs().first { $0.chip.id == Self.work }?.connection
    }

    /// The title of the line's button, `nil` with no line.
    func button() -> String? {
        list.flatMap { text($0, WorkID.connectAgain(Self.work)) }
    }

    func stop() async {
        // A dial that waits would hold the end of the connection.
        await machine.set(.refuse)
        await app.stop()
        UserDefaults.standard.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }
}

@MainActor
private func withA1704b(_ mode: A1704bMachine.Mode, _ test: @MainActor (A1704bBench) async throws -> Void) async throws {
    let bench = try A1704bBench(A1704bMachine(mode))
    do {
        try await test(bench)
    } catch {
        await bench.stop()
        throw error
    }
    await bench.stop()
}

private func a1704bNotice(_ hostID: String, _ name: String, connecting: Bool = false) -> UnansweredNotice {
    UnansweredNotice(
        hostID: hostID,
        text: "\(name) does not answer (Could not connect to the server. (NSURLErrorDomain -1004), from kCFErrorDomainCFNetwork -1004). "
            + "Check that Tailscale is connected on both Macs, and that the engine runs there (bastion doctor).",
        connecting: connecting)
}

@MainActor
@Suite(.serialized)
struct A1704bConnectAgainTests {
    // MARK: Above the chat in front

    @Test func a1704b_theLineOverAChatHasConnectAgain_connectingWhileAnAttemptRuns_andGoesWhenTheMachineAnswers() throws {
        let window = try Fixture.dockWindow(style: StyleModel(defaults: MemoryDefaults()))
        defer { Theme.style = Theme.defaultStyle }
        let chat = try #require(window.chat)
        var connects: [String] = []
        let notice = a1704bNotice("work", "Work Mac")
        chat.showUnanswered([notice.hostID: notice]) { connects.append($0) }
        #expect(chat.showNotice(notice), "a chat is in front")
        chat.render()
        window.root.layoutSubtreeIfNeeded()
        let pane = chat.pane

        // The line of the chat, with its button.
        #expect(chat.lastError == notice.text)
        #expect(isShown(pane, ChatShellID.notice) && text(pane, ChatShellID.notice) == notice.text)
        #expect(isShown(pane, ChatShellID.noticeConnectAgain) && text(pane, ChatShellID.noticeConnectAgain) == "Connect again")
        let field = try #require(find(pane, ChatShellID.notice) as? NSTextField)
        let textFrame = topFrame(field, in: pane)
        let buttonFrame = topFrame(try #require(find(pane, ChatShellID.noticeConnectAgain)), in: pane)
        let closeFrame = topFrame(try #require(find(pane, ChatShellID.noticeClose)), in: pane)
        let box = topFrame(try #require(find(pane, ComposerID.box)), in: pane)
        #expect(buttonFrame.minX > textFrame.maxX && closeFrame.minX > buttonFrame.maxX, "the text, then its button, then its x")
        #expect(textFrame.minX >= box.minX && closeFrame.maxX <= box.maxX, "as wide as the box of the composer")
        #expect(max(textFrame.maxY, buttonFrame.maxY, closeFrame.maxY) <= box.minY, "above the composer")
        #expect(buttonFrame.height == Theme.Chat.noticeButtonHeight)
        // What to check is never cut: the text wraps in its room.
        let needed = try #require(field.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: textFrame.width, height: 10_000)))
        #expect(needed.height <= textFrame.height + 0.5, "\(needed.height) in \(textFrame.height)")
        #expect(textFrame.height > Theme.Chat.noticeLineHeight, "this text takes more than one line beside the button")
        try Snapshotter.png(of: window.root, size: Theme.Metric.referenceSize).write(to: shotsDir.appendingPathComponent("a1704b-chat.png"))

        // A click does what the host chip's item does, for that machine.
        #expect(press(pane, ChatShellID.noticeConnectAgain))
        #expect(connects == ["work"])

        // While an attempt runs, the button says so and takes no click.
        chat.showUnanswered([notice.hostID: a1704bNotice("work", "Work Mac", connecting: true)]) { connects.append($0) }
        chat.render()
        #expect(text(pane, ChatShellID.noticeConnectAgain) == "Connecting…")
        #expect(!press(pane, ChatShellID.noticeConnectAgain))
        #expect(connects == ["work"])

        // The attempt failed: the button comes back.
        chat.showUnanswered([notice.hostID: notice]) { connects.append($0) }
        chat.render()
        #expect(text(pane, ChatShellID.noticeConnectAgain) == "Connect again")
        #expect(press(pane, ChatShellID.noticeConnectAgain))
        #expect(connects == ["work", "work"])

        // The machine answers: the line goes.
        chat.showUnanswered([:]) { connects.append($0) }
        chat.render()
        #expect(chat.lastError == nil)
        #expect(!isShown(pane, ChatShellID.notice) && !isShown(pane, ChatShellID.noticeConnectAgain))

        // Another notice in its place keeps no button, on one line as before.
        chat.showUnanswered([notice.hostID: notice]) { connects.append($0) }
        #expect(chat.showNotice(notice))
        chat.showNotice("The files were not restored: a turn runs in this workspace")
        chat.render()
        window.root.layoutSubtreeIfNeeded()
        #expect(text(pane, ChatShellID.notice) == "The files were not restored: a turn runs in this workspace")
        #expect(isShown(pane, ChatShellID.notice) && !isShown(pane, ChatShellID.noticeConnectAgain))
        #expect(field.maximumNumberOfLines == 1)

        // The x of a line with the button takes it away, button and all.
        #expect(chat.showNotice(notice))
        chat.render()
        #expect(isShown(pane, ChatShellID.noticeConnectAgain))
        #expect(press(pane, ChatShellID.noticeClose))
        #expect(chat.lastError == nil && !isShown(pane, ChatShellID.noticeConnectAgain))
        window.close()
    }

    // MARK: At the top of the list

    @Test func a1704b_theLineAtTheTopOfTheList_staysAboveWhatScrolls_andItsButtonsSayWhichMachine() throws {
        let rows = (1...16).map { WorkspaceRow(id: "w\($0)", name: "workspace \($0)", branch: "b\($0)", status: .ready, detail: "", portBase: 41000) }
        let sections = [OrganizationSection(id: "o1", name: "Personal", projects: [ProjectSection(id: "p1", name: "fitfight", isGit: true, rows: rows)])]
        let view = WorkspaceListView(sections: sections, selectedWorkspaceID: nil)
        let size = NSSize(width: WorkMetric.panelWidth, height: 420)
        let window = host(view, size: size)
        defer { window.close() }
        var connects: [String] = []
        var closes: [String] = []
        view.onConnectAgain = { connects.append($0) }
        view.onCloseUnanswered = { closes.append($0) }
        let notice = a1704bNotice("rec-work", "Work Mac")
        view.unanswered = [notice]
        view.layoutSubtreeIfNeeded()

        let line = try #require(find(view, WorkID.unanswered("rec-work")))
        #expect(text(view, WorkID.unansweredText("rec-work")) == notice.text)
        #expect(text(view, WorkID.connectAgain("rec-work")) == "Connect again")
        let lineFrame = topFrame(line, in: view)
        #expect(lineFrame.minY == Theme.List.top && lineFrame.minX == Theme.List.inset && lineFrame.maxX == size.width - Theme.List.inset)
        let heading = try #require(find(view, WorkID.organization("o1")))
        #expect(topFrame(heading, in: view).minY >= lineFrame.maxY + Theme.List.top, "the list starts under the line")
        // The whole text shows, then the button, inside the line.
        let field = try #require(find(view, WorkID.unansweredText("rec-work")) as? NSTextField)
        let textFrame = topFrame(field, in: view)
        let needed = try #require(field.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: textFrame.width, height: 10_000)))
        #expect(needed.height <= textFrame.height + 0.5)
        let buttonFrame = topFrame(try #require(find(view, WorkID.connectAgain("rec-work"))), in: view)
        let closeFrame = topFrame(try #require(find(view, WorkID.unansweredClose("rec-work"))), in: view)
        #expect(buttonFrame.minY >= textFrame.maxY && lineFrame.contains(buttonFrame) && lineFrame.contains(closeFrame))
        #expect(closeFrame.minX >= textFrame.maxX, "the x at the right of the text")
        try Snapshotter.png(of: view, size: size).write(to: shotsDir.appendingPathComponent("a1704b-list.png"))

        // Scrolled to its end, the list moves under the line, which stays.
        let scroll = try #require(view.subviews.first { $0 is NSScrollView } as? NSScrollView)
        #expect(scroll.frame.minY == lineFrame.maxY)
        let last = try #require(find(view, WorkID.addProject))
        scroll.documentView?.scrollToVisible(last.frame)
        view.layoutSubtreeIfNeeded()
        #expect(topFrame(line, in: view) == lineFrame)

        // Each button sends its machine.
        #expect(press(view, WorkID.connectAgain("rec-work")))
        #expect(connects == ["rec-work"])

        // An attempt runs: the same line says so, and its button takes no click.
        view.unanswered = [a1704bNotice("rec-work", "Work Mac", connecting: true)]
        #expect(find(view, WorkID.unanswered("rec-work")) === line)
        #expect(text(view, WorkID.connectAgain("rec-work")) == "Connecting…")
        #expect(!press(view, WorkID.connectAgain("rec-work")))
        #expect(connects == ["rec-work"])

        // Two machines: one line each, in their order.
        view.unanswered = [notice, a1704bNotice("rec-lab", "Lab Mac")]
        view.layoutSubtreeIfNeeded()
        let second = topFrame(try #require(find(view, WorkID.unanswered("rec-lab"))), in: view)
        let first = topFrame(try #require(find(view, WorkID.unanswered("rec-work"))), in: view)
        #expect(second.minY == first.maxY + Theme.List.top && scroll.frame.minY == second.maxY)
        #expect(press(view, WorkID.unansweredClose("rec-lab")))
        #expect(closes == ["rec-lab"])

        // None: the list starts at the top again.
        view.unanswered = []
        view.layoutSubtreeIfNeeded()
        #expect(find(view, WorkID.unanswered("rec-work")) == nil && scroll.frame.minY == 0)
    }

    // MARK: The app, with no chat in front

    @Test func a1704b_withNoChatInFront_theLineIsOnTheList_connectAgainTriesAtOnce_andTheLineGoesWhenTheMachineAnswers() async throws {
        try await withA1704b(.refuse) { bench in
            try await bench.addWorkMac()
            try await a35Until("the line is at the top of the list") { bench.button() == "Connect again" }
            #expect(bench.app.chat.shown == nil && bench.app.chat.lastError == nil, "a first run: no chat in front to show it")
            let list = try #require(bench.list)
            let words = try #require(text(list, WorkID.unansweredText(A1704bBench.work)))
            #expect(words.hasPrefix("Work Mac does not answer (") && words.hasSuffix("). Check that Tailscale is connected on both Macs, and that the engine runs there (bastion doctor)."), "\(words)")
            #expect(bench.app.lastNotice?.hasPrefix("Work Mac does not answer") == true)
            #expect(bench.state() == .disconnected)
            #expect(await bench.machine.dials == 1, "the next try waits 600 seconds")

            // A click tries at once; while that attempt runs the button says so and takes no click.
            await bench.machine.set(.hold)
            #expect(press(list, WorkID.connectAgain(A1704bBench.work)))
            try await a35Until("the attempt runs") { await bench.machine.holding == 1 && bench.button() == "Connecting…" }
            #expect(!press(list, WorkID.connectAgain(A1704bBench.work)))
            #expect(await bench.machine.dials == 2)

            // The machine answers: the line goes.
            await bench.machine.set(.answer)
            try await a35Until("Work Mac is ready and the line is gone") {
                bench.state() == .ready && bench.list.map { find($0, WorkID.unanswered(A1704bBench.work)) == nil } == true
            }
            #expect(bench.app.chat.unanswered.isEmpty)
        }
    }

    @Test func a1704b_aNoticeThatComesWhileAnAttemptRunsSaysConnecting_untilTheAttemptEnds_andItsXHidesIt() async throws {
        try await withA1704b(.hold) { bench in
            try await bench.addWorkMac()
            // The first dial waits: the notice comes during the attempt, which "Connect again" could not help.
            try await a35Until("the line says Connecting…") { bench.button() == "Connecting…" }
            #expect(bench.state() == .connecting)
            #expect(await bench.machine.holding == 1)

            // The attempt fails: "Connect again" comes back.
            await bench.machine.set(.refuse)
            try await a35Until("the button is back") { bench.button() == "Connect again" && bench.state() == .disconnected }

            // Its x hides the line, which does not come back while the machine still does not answer.
            let list = try #require(bench.list)
            #expect(press(list, WorkID.unansweredClose(A1704bBench.work)))
            try await a35Until("the line is gone") { bench.list.map { find($0, WorkID.unanswered(A1704bBench.work)) == nil } == true }
            bench.app.connectAgain(A1704bBench.work)
            try await a35Until("the next attempt failed too") { await bench.machine.dials == 2 && bench.state() == .disconnected }
            #expect(bench.list.map { find($0, WorkID.unanswered(A1704bBench.work)) == nil } == true)
        }
    }

    // MARK: The fixture

    @Test func a1704b_theFixtureShowsTheLineOverTheChatAndOnTheListOfAFirstRun() throws {
        let overChat = try Fixture.dockWindow(style: StyleModel(defaults: MemoryDefaults()))
        defer { Theme.style = Theme.defaultStyle }
        overChat.showNotAnsweringSample(nil)
        overChat.root.layoutSubtreeIfNeeded()
        #expect(isShown(overChat.root, ChatShellID.noticeConnectAgain))
        #expect(text(overChat.root, ChatShellID.noticeConnectAgain) == "Connect again")
        #expect(text(overChat.root, ChatShellID.notice) == A1704bSample.notice(connecting: false).text)
        overChat.close()

        let firstRun = try Fixture.dockWindow(style: StyleModel(defaults: MemoryDefaults()))
        firstRun.showNotAnsweringSample("list-connecting")
        firstRun.root.layoutSubtreeIfNeeded()
        let hostID = A1704bSample.workMac.id
        #expect(isShown(firstRun.root, WorkID.unanswered(hostID)))
        #expect(text(firstRun.root, WorkID.connectAgain(hostID)) == "Connecting…")
        #expect(firstRun.dock.model.panels.contains(GetStartedController.panelID))
        #expect(!firstRun.dock.model.panels.contains { $0.hasPrefix("chat:") }, "no chat in the window")
        firstRun.close()
    }
}
