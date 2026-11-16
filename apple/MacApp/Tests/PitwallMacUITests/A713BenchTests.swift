import AppKit
import Foundation
import PitwallKit
import Testing

@testable import PitwallMacUI

// Card A713: a host in memory for the tests of the Mac's model (presence, the
// size rule, the texts of an update). It speaks the version that the test
// gives, lists its terminals in the snapshot of the `host` stream, answers
// each `term:` subscribe with an empty snapshot at the terminal's size, and
// sizes a terminal as the engine does: a `resize_terminal` that changes the
// size publishes `terminal_upserted` to every viewer (CONTRACTS-7.md 11.1).
// No engine, and the window is never shown.

actor A713Host {
    private struct Link {
        var queue: [Data?] = []
        var waiter: CheckedContinuation<Data?, Never>?
        var open = true
    }

    private var links: [Int: Link] = [:]
    private var newest = 0
    private var hostHandle: UInt32 = 0
    private var hostSeq: UInt64 = 0
    /// The size of each terminal, in the order they were made.
    private var sizes: [(id: String, size: TerminalSizeRule.Size)] = []
    /// The handle of each subscribed `term:` stream, by terminal ID.
    private var termHandles: [String: UInt32] = [:]
    private(set) var version: UInt32
    /// Answers each `hello` with this `reject` when set.
    private var reject: PWReject?
    private(set) var commands: [PWCommand] = []
    private(set) var dials = 0
    /// While true, a `hello` waits for `releaseHello`: the Mac is not connected.
    private var holdsHello = false
    private var heldHello: (link: Int, frame: Data)?

    /// The chats of the one workspace "w-1" of the snapshot. None: no workspace.
    private let chats: [String]

    init(version: UInt32, terminals: [(String, TerminalSizeRule.Size)] = [], chats: [String] = []) {
        self.version = version
        sizes = terminals.map { (id: $0.0, size: $0.1) }
        self.chats = chats
    }

    func set(reject: PWReject?) { self.reject = reject }

    func holdHello() { holdsHello = true }

    /// While true, a `resize_terminal` is answered but the size waits: the
    /// Mac's sizes are on their way.
    private var holdsResizes = false
    private var heldResizes: [(id: String, size: TerminalSizeRule.Size)] = []

    func holdResizes() { holdsResizes = true }

    /// While true, a `resize_terminal` gets no answer and changes nothing:
    /// its command waits on the Mac, which sends it again after a reconnect.
    private var holdsAnswers = false
    private var heldAnswers: [(link: Int, command: PWCommand)] = []

    func holdAnswers() { holdsAnswers = true }

    var heldAnswerCount: Int { heldAnswers.count }

    /// Each held `resize_terminal` of the newest connection takes effect, in
    /// order, and is answered. The ones of a connection that was cut never
    /// reached the engine: the Mac sent them again.
    func releaseAnswers() {
        holdsAnswers = false
        for (link, command) in heldAnswers where link == newest {
            if case .resizeTerminal(let resize)? = command.body {
                setSize(resize.terminalID, TerminalSizeRule.Size(cols: Int(resize.cols), rows: Int(resize.rows)))
            }
            answer(command, on: newest)
        }
        heldAnswers = []
    }

    /// The oldest held `resize_terminal` of the newest connection takes
    /// effect and is answered; the others keep waiting.
    func releaseOldestAnswer() {
        guard let index = heldAnswers.firstIndex(where: { $0.link == newest }) else { return }
        let command = heldAnswers.remove(at: index).command
        if case .resizeTerminal(let resize)? = command.body {
            setSize(resize.terminalID, TerminalSizeRule.Size(cols: Int(resize.cols), rows: Int(resize.rows)))
        }
        answer(command, on: newest)
    }

    private func answer(_ command: PWCommand, on link: Int) {
        var done = PWHostMessage()
        done.commandResult.commandID = command.commandID
        done.commandResult.result = .done(PWDone())
        push(link, done)
    }

    /// The start count of the engine: the epoch of the `host` stream.
    private var engineStarts: UInt32 = 1

    /// The engine stops and starts again, with these sizes (it may not have
    /// written the last ones), and the Mac connects again.
    func restartEngine(sizes: [String: TerminalSizeRule.Size]) {
        engineStarts += 1
        for index in self.sizes.indices { self.sizes[index].size = sizes[self.sizes[index].id] ?? self.sizes[index].size }
        cut(newest)
    }

    /// The process of a terminal ends: its record says so.
    func endTerminal(_ terminalID: String) {
        guard let size = size(of: terminalID) else { return }
        var ended = info(terminalID, size)
        ended.state = .exited
        hostSeq += 1
        var message = PWHostMessage()
        message.hostEvent.handle = hostHandle
        message.hostEvent.seq = hostSeq
        message.hostEvent.event = .terminalUpserted(ended)
        push(newest, message)
    }

    var heldResizeCount: Int { heldResizes.count }

    /// The oldest size on its way reaches the terminal.
    func applyOldestResize() {
        guard !heldResizes.isEmpty else { return }
        let resize = heldResizes.removeFirst()
        setSize(resize.id, resize.size)
    }

    func releaseHello() throws {
        holdsHello = false
        guard let held = heldHello else { return }
        heldHello = nil
        try received(held.link, held.frame)
    }

    /// Every `resize_terminal` that the Mac sent for a terminal, in order.
    func resizes(of terminalID: String) -> [TerminalSizeRule.Size] {
        commands.compactMap { command in
            guard case .resizeTerminal(let resize)? = command.body, resize.terminalID == terminalID else { return nil }
            return TerminalSizeRule.Size(cols: Int(resize.cols), rows: Int(resize.rows))
        }
    }

    /// Every `set_presence` that the Mac sent, in order.
    var presences: [PWSetPresence] {
        commands.compactMap { if case .setPresence(let presence)? = $0.body { presence } else { nil } }
    }

    func size(of terminalID: String) -> TerminalSizeRule.Size? { sizes.first { $0.id == terminalID }?.size }

    /// Another device sizes a terminal, as a phone's "Fit to this phone" does.
    func resizeByOtherDevice(_ terminalID: String, to size: TerminalSizeRule.Size) { setSize(terminalID, size) }

    /// A new `resume_reset` on the `term:` stream that is open: the stream
    /// starts again from a snapshot, on the same connection.
    func resetStream(_ terminalID: String) {
        guard let handle = termHandles[terminalID], let size = size(of: terminalID) else { return }
        push(newest, termReset(handle, size))
    }

    /// Ends the newest connection: the Mac dials again.
    func cutNewest() { cut(newest) }

    func accept() -> Int {
        newest += 1
        dials += 1
        links[newest] = Link()
        return newest
    }

    func next(_ link: Int) async -> Data? {
        if links[link]?.queue.isEmpty == false { return links[link]?.queue.removeFirst() ?? nil }
        guard links[link]?.open == true else { return nil }
        return await withCheckedContinuation { links[link]?.waiter = $0 }
    }

    func cut(_ link: Int) {
        guard links[link]?.open == true else { return }
        links[link]?.open = false
        push(link, nil)
    }

    private func push(_ link: Int, _ frame: Data?) {
        if let waiter = links[link]?.waiter {
            links[link]?.waiter = nil
            waiter.resume(returning: frame)
        } else {
            links[link]?.queue.append(frame)
        }
    }

    private func push(_ link: Int, _ message: PWHostMessage) {
        if let frame = try? FrameCodec.encode(message) { push(link, frame) }
    }

    private func info(_ id: String, _ size: TerminalSizeRule.Size) -> PWTerminalInfo {
        var info = PWTerminalInfo()
        info.terminalID = id
        info.title = "shell"
        info.folder = "/tmp"
        info.state = .running
        info.epoch = 1
        info.cols = UInt32(size.cols)
        info.rows = UInt32(size.rows)
        return info
    }

    private func termReset(_ handle: UInt32, _ size: TerminalSizeRule.Size) -> PWHostMessage {
        var message = PWHostMessage()
        message.resumeReset.handle = handle
        message.resumeReset.epoch = 1
        message.resumeReset.reason = .first
        message.resumeReset.terminal.cols = UInt32(size.cols)
        message.resumeReset.terminal.rows = UInt32(size.rows)
        return message
    }

    /// A project with one ready workspace "w-1" and its chats.
    private func workspace(_ snapshot: inout PWHostSnapshot) {
        var project = PWProject()
        project.projectID = "p-1"
        project.name = "ide"
        var workspace = PWWorkspace()
        workspace.workspaceID = "w-1"
        workspace.projectID = "p-1"
        workspace.name = "main"
        workspace.state = .ready
        snapshot.projects = [project]
        snapshot.workspaces = [workspace]
        snapshot.chats = chats.enumerated().map { index, id in
            var chat = PWChat()
            chat.chatID = id
            chat.workspaceID = "w-1"
            chat.title = id
            chat.createdMs = UInt64(index + 1)
            return chat
        }
    }

    /// The engine's step: a size that changes publishes the terminal again.
    private func setSize(_ terminalID: String, _ size: TerminalSizeRule.Size) {
        guard let index = sizes.firstIndex(where: { $0.id == terminalID }), sizes[index].size != size else { return }
        sizes[index].size = size
        hostSeq += 1
        var message = PWHostMessage()
        message.hostEvent.handle = hostHandle
        message.hostEvent.seq = hostSeq
        message.hostEvent.event = .terminalUpserted(info(terminalID, size))
        push(newest, message)
    }

    func received(_ link: Int, _ frame: Data) throws {
        guard links[link]?.open == true else { throw TransportError.notConnected("cut") }
        guard case .message(let message)? = try? FrameCodec.decodeFromClient(frame) else { return }
        var reply = PWHostMessage()
        switch message.body {
        case .hello:
            if holdsHello {
                heldHello = (link, frame)
                return
            }
            if let reject {
                reply.reject = reject
            } else {
                reply.welcome.protocol = version
                reply.welcome.hostID = "host-a713"
            }
        case .ping(let ping):
            reply.pong.nonce = ping.nonce
        case .subscribe(let subscribe):
            if subscribe.stream == "host" {
                hostHandle = subscribe.handle
                hostSeq = 0
                reply.resumeReset.epoch = engineStarts
                reply.resumeReset.handle = subscribe.handle
                reply.resumeReset.reason = .snapshotOnly
                reply.resumeReset.host.seq = 0
                reply.resumeReset.host.snapshot.terminals = sizes.map { info($0.id, $0.size) }
                if !chats.isEmpty { workspace(&reply.resumeReset.host.snapshot) }
            } else if subscribe.stream.hasPrefix("term:") {
                let id = String(subscribe.stream.dropFirst(5))
                guard let size = size(of: id) else { return }
                termHandles[id] = subscribe.handle
                reply = termReset(subscribe.handle, size)
            } else {
                return
            }
        case .command(let command):
            commands.append(command)
            if case .resizeTerminal(let resize)? = command.body, resize.terminalID != A713Bench.marker {
                if holdsAnswers {
                    heldAnswers.append((link, command))
                    return
                }
                let size = TerminalSizeRule.Size(cols: Int(resize.cols), rows: Int(resize.rows))
                if holdsResizes { heldResizes.append((resize.terminalID, size)) } else { setSize(resize.terminalID, size) }
            }
            answer(command, on: link)
            return
        default:
            return
        }
        push(link, reply)
    }
}

private struct A713Dialer: TransportDialer {
    let host: A713Host

    func dial() async throws -> any Transport {
        A713Transport(host: host, link: await host.accept())
    }
}

private struct A713Transport: Transport {
    let host: A713Host
    let link: Int

    func send(_ frame: Data) async throws { try await host.received(link, frame) }
    func receive() async throws -> Data? { await host.next(link) }
    func close() async { await host.cut(link) }
}

private struct A713Tokens: TokenStore {
    func token(forHost hostID: String) throws -> String? { "token" }
    func setToken(_ token: String?, forHost hostID: String) throws {}
}

@MainActor
private final class A713QuietPoster: NotificationPoster {
    var onOpen: (@MainActor (_ chatID: String, _ workspaceID: String) -> Void)?
    func requestPermission() {}
    func post(id: String, notification: ChatNotification) {}
}

/// The Mac app's model in a window that is never shown, joined to one
/// scripted host on the tailnet. No engine starts: the config only names
/// where it would be.
@MainActor
final class A713Bench {
    let app: AppModel
    let host: A713Host
    let window: NSWindow
    let record: HostRecord
    /// The connection of the app to the host.
    let connection: Connection
    /// The terminal ID of the marker command of `settle`.
    nonisolated static let marker = "marker"
    private let suite: String

    init(
        version: UInt32 = 2, terminals: [(String, TerminalSizeRule.Size)] = [], chats: [String] = [], reject: PWReject? = nil,
        name: String = "home-mac"
    ) async throws {
        let suite = "pitwall.test.a713.\(UUID().uuidString)"
        self.suite = suite
        let host = A713Host(version: version, terminals: terminals, chats: chats)
        await host.set(reject: reject)
        self.host = host
        let root = URL(fileURLWithPath: "/tmp/pw-a713-\(UUID().uuidString.prefix(8))")
        app = AppModel(
            config: AppConfig(
                enginePath: root.appendingPathComponent("pitwalld"), toolPath: root.appendingPathComponent("pitwall"),
                hostsFile: root.appendingPathComponent("hosts.json"), localRoot: root),
            tokens: A713Tokens(), defaults: try #require(UserDefaults(suiteName: suite)))
        app.notifier = Notifier(bundleIdentifier: nil, makePoster: { A713QuietPoster() })
        // A titled window that is never shown: its number reaches the key
        // events of the tests, as in the tests of card A714.
        _ = NSApplication.shared
        window = NSWindow(contentRect: NSRect(origin: .zero, size: Theme.Metric.referenceSize), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = app.shell
        app.shell.layoutSubtreeIfNeeded()
        record = HostRecord(
            id: "host-1", name: name, shortName: name, colorHex: "#5b8def",
            endpoint: .webSocket(url: URL(string: "ws://100.64.0.1:7433/pitwall") ?? URL(fileURLWithPath: "/")), deviceID: "device-mac")
        let connection = Connection(
            dialer: A713Dialer(host: host), credentials: Credentials(deviceID: "device-mac", token: "token", build: "test"),
            timing: ConnectionTiming(pingInterval: 30, handshakeTimeout: 5, probeTimeout: 0.2, reconnectDelays: [0]))
        self.connection = connection
        app.makeConnection = { _ in connection }
        try await app.connect(record)
    }

    func stop() async {
        await app.stop()
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    /// Waits until every terminal of the host is live in the window.
    func untilLive(_ count: Int) async throws {
        try await a35Until("\(count) live tabs") {
            self.app.shell.model.tabs.count == count && self.app.shell.model.tabs.allSatisfy { $0.status == .live }
        }
    }

    /// The grid of the view of a terminal.
    func grid(_ terminalID: String) throws -> TerminalSizeRule.Size {
        let surface = try #require(app.surface(of: terminalID))
        return TerminalSizeRule.Size(cols: surface.cols, rows: surface.rows)
    }

    /// The owner makes the window this size, and the shell lays it out.
    func resizeWindow(_ size: NSSize) {
        window.setContentSize(size)
        app.shell.layoutSubtreeIfNeeded()
    }

    /// Lets the tasks of the model run, then waits for a positive sign: a
    /// marker command on the app's connection, answered by the host. Every
    /// command that the model started before it reached the host first.
    func settle() async throws {
        for _ in 0..<4 { await Task.yield() }
        var marker = PWResizeTerminal()
        marker.terminalID = Self.marker
        marker.cols = 2
        marker.rows = 2
        let connection = connection
        let answered = Task { _ = try? await connection.run(.resizeTerminal(marker)); return true }
        var done = false
        Task { @MainActor in done = await answered.value }
        try await a35Until("the host answered the marker") { done }
    }
}
