import AppKit
import Foundation
import PitwallKit
import Testing

@testable import PitwallMacUI

// Shared by the tests of card A35 (lead): the fixture window of design 15
// joined to a host in memory that the test scripts, as in the tests of card
// A23, with the `git:` stream and the events of the `host` stream of part 6.

/// A value that the answers of a scripted host and the test both change.
final class Shared<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value

    init(_ value: Value) { stored = value }

    var value: Value {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }

    func change(_ change: (inout Value) -> Void) {
        lock.withLock { change(&stored) }
    }
}

actor A35Host {
    private struct Link {
        var queue: [Data?] = []
        var waiter: CheckedContinuation<Data?, Never>?
        var open = true
    }

    private var links: [Int: Link] = [:]
    private var newest = 0
    private var hostHandle: UInt32 = 0
    private var hostSeq: UInt64 = 0
    /// The names of the streams that were subscribed (not `host`), in order.
    private(set) var subscribed: [String] = []
    private var handles: [UInt32: String] = [:]
    private(set) var unsubscribed: [String] = []
    private(set) var commands: [PWCommand] = []
    private var answer: @Sendable (PWCommand) -> PWCommandResult.OneOf_Result? = { _ in nil }
    /// What a subscribe to a `git:` stream answers, by the workspace ID.
    private var gitStates: [String: PWGitState] = [:]
    /// The commands that wait until the test lets them go.
    private var held: [(link: Int, command: PWCommand)] = []
    private var holds: @Sendable (PWCommand) -> Bool = { _ in false }

    func set(answer: @escaping @Sendable (PWCommand) -> PWCommandResult.OneOf_Result?) { self.answer = answer }

    func hold(_ which: @escaping @Sendable (PWCommand) -> Bool) { holds = which }

    func release() {
        holds = { _ in false }
        for item in held { reply(to: item.command, on: item.link) }
        held = []
    }

    func setGit(_ state: PWGitState, of workspaceID: String) { gitStates[workspaceID] = state }

    /// Checker of A35: the `git:` streams that the host ends with an error,
    /// now and at each subscribe after (a worktree that is gone, a git that
    /// does not run: `git_state` of the engine fails each time).
    private var gitEnds: [String: String] = [:]

    func endGit(of workspaceID: String, message: String) {
        gitEnds[workspaceID] = message
        guard let handle = handles.first(where: { $0.value == "git:\(workspaceID)" })?.key else { return }
        handles[handle] = nil
        push(gitEnd(handle, message))
    }

    private func gitEnd(_ handle: UInt32, _ text: String) -> PWHostMessage {
        var message = PWHostMessage()
        message.streamError.handle = handle
        message.streamError.ended = true
        message.streamError.error.code = .failedPrecondition
        message.streamError.error.message = text
        return message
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

    private func push(_ message: PWHostMessage) {
        if let frame = try? FrameCodec.encode(message) { push(newest, frame) }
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

    /// A new state on the `git:` stream of a workspace that is subscribed.
    func sendGit(_ state: PWGitState, of workspaceID: String) {
        gitStates[workspaceID] = state
        guard let handle = handles.first(where: { $0.value == "git:\(workspaceID)" })?.key else { return }
        var message = PWHostMessage()
        message.gitEvent.handle = handle
        message.gitEvent.seq = 1
        message.gitEvent.state = state
        push(message)
    }

    /// An event of the `host` stream, with the next number.
    func sendHost(_ event: PWHostEvent.OneOf_Event) {
        hostSeq += 1
        var message = PWHostMessage()
        message.hostEvent.handle = hostHandle
        message.hostEvent.seq = hostSeq
        message.hostEvent.event = event
        push(message)
    }

    /// An event of the `session:` stream of a chat that is subscribed.
    func sendSession(_ event: PWAgentEvent, of chatID: String) {
        guard let handle = handles.first(where: { $0.value == "session:\(chatID)" })?.key else { return }
        var message = PWHostMessage()
        message.sessionEvent.handle = handle
        message.sessionEvent.event = event
        push(message)
    }

    /// The first reset of the `session:` stream of a chat: its record.
    func resetSession(_ chat: PWChat) {
        guard let handle = handles.first(where: { $0.value == "session:\(chat.chatID)" })?.key else { return }
        var message = PWHostMessage()
        message.resumeReset.handle = handle
        message.resumeReset.epoch = 1
        message.resumeReset.reason = .first
        message.resumeReset.session.chat = chat
        push(message)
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
            if subscribe.stream == "host" {
                hostHandle = subscribe.handle
                hostSeq = 0
                reply.resumeReset.handle = subscribe.handle
                reply.resumeReset.reason = .snapshotOnly
                reply.resumeReset.host.seq = 0
                break
            }
            subscribed.append(subscribe.stream)
            handles[subscribe.handle] = subscribe.stream
            if subscribe.stream.hasPrefix("git:"), let text = gitEnds[String(subscribe.stream.dropFirst(4))] {
                handles[subscribe.handle] = nil
                reply = gitEnd(subscribe.handle, text)
                break
            }
            guard subscribe.stream.hasPrefix("git:"), let state = gitStates[String(subscribe.stream.dropFirst(4))] else { return }
            reply.resumeReset.handle = subscribe.handle
            reply.resumeReset.reason = .first
            reply.resumeReset.git.state = state
        case .unsubscribe(let unsubscribe):
            unsubscribed.append(handles[unsubscribe.handle] ?? "handle \(unsubscribe.handle)")
            handles[unsubscribe.handle] = nil
            return
        case .command(let command):
            commands.append(command)
            if holds(command) {
                held.append((link, command))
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

private struct A35Dialer: TransportDialer {
    let host: A35Host

    func dial() async throws -> any Transport {
        A35Transport(host: host, link: await host.accept())
    }
}

private struct A35Transport: Transport {
    let host: A35Host
    let link: Int

    func send(_ frame: Data) async throws { try await host.received(link, frame) }
    func receive() async throws -> Data? { await host.next(link) }
    func close() async { await host.cut(link) }
}

@MainActor
func a35Until(_ what: String, _ done: @MainActor () async -> Bool) async throws {
    // The lead (18 Nov): 30 seconds, not 10. The whole suite runs to its
    // end since A920, and under its load a wait of 10 ran out now and then
    // (a713a_, a713_); a wait that holds is as quick as before.
    let deadline = ContinuousClock.now + .seconds(30)
    while !(await done()) {
        guard ContinuousClock.now < deadline else {
            Issue.record("not in 30 seconds: \(what)")
            throw CancellationError()
        }
        try await Task.sleep(for: .milliseconds(5))
    }
}

/// The workspace and the host of the fixture window of design 15.
let a35Workspace = Fixture.chatWorkspaceID

/// The fixture window of design 15's sample on the dock (card A920:
/// `FixtureDock`), in a window that is never shown, joined to a scripted
/// host.
@MainActor
final class A35Bench {
    let window: FixtureDock
    let host = A35Host()
    let connection: Connection
    private var reader: Task<Void, Never>?
    private let nsWindow: NSWindow
    /// The addresses that the review opened in the browser.
    var opened: [URL] = []

    /// The dock window's title bar and dock, where its views are.
    var root: NSView { window.root }
    var review: ReviewController { window.review }
    var chat: ChatController { window.chat }

    /// `git`: what the `git:` stream of the workspace says first.
    /// `answer`: what the host answers to each command.
    init(drawer: DrawerKind? = nil, git: PWGitState? = nil, answer: (@Sendable (PWCommand) -> PWCommandResult.OneOf_Result?)? = nil) async throws {
        if let git { await host.setGit(git, of: a35Workspace) }
        if let answer { await host.set(answer: answer) }
        window = try FixtureDock.chat(drawer: drawer)
        nsWindow = try #require(window.dock.window)
        connection = Connection(
            dialer: A35Dialer(host: host), credentials: Credentials(deviceID: "device", token: "token", build: "test"),
            timing: ConnectionTiming(pingInterval: 30, handshakeTimeout: 5, probeTimeout: 0.2, reconnectDelays: [0]))
        var ready = false
        let connection = connection
        reader = Task { @MainActor in
            for await event in connection.events {
                if case .state(.ready) = event { ready = true }
            }
        }
        await connection.start()
        try await a35Until("the connection is ready") { ready }
        window.review.openURL = { [weak self] url in self?.opened.append(url) }
        window.review.confirmDiscard = { _ in true }
        window.connect(connection, review: true)
        root.layoutSubtreeIfNeeded()
    }

    func stop() async {
        await review.stop()
        await connection.stop()
        reader?.cancel()
    }

    /// The commands that the host got, of one kind.
    func commands<T>(_ pick: @escaping @Sendable (PWCommand.OneOf_Body) -> T?) async -> [T] {
        await host.commands.compactMap { $0.body.flatMap(pick) }
    }

    func layout() { root.layoutSubtreeIfNeeded() }

    func key(_ code: UInt16, _ characters: String, _ flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: nsWindow.windowNumber, context: nil,
                characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code))
    }
}

@MainActor
func withA35(
    drawer: DrawerKind? = nil, git: PWGitState? = nil, answer: (@Sendable (PWCommand) -> PWCommandResult.OneOf_Result?)? = nil,
    _ test: @MainActor (A35Bench) async throws -> Void
) async throws {
    let bench = try await A35Bench(drawer: drawer, git: git, answer: answer)
    do {
        try await test(bench)
    } catch {
        await bench.stop()
        throw error
    }
    await bench.stop()
}

/// The answer `file` of a host for a text.
func a35File(_ path: String, _ text: String, revision: String, written: Bool = false, withData: Bool = true) -> PWCommandResult.OneOf_Result {
    var file = PWFileContent()
    file.path = path
    file.revision = revision
    file.bytes = UInt64(text.utf8.count)
    if withData { file.data = Data(text.utf8) }
    file.text = true
    file.written = written
    return .file(file)
}

func a35Error(_ code: PWErrorCode, _ message: String) -> PWCommandResult.OneOf_Result {
    var error = PWError()
    error.code = code
    error.message = message
    return .error(error)
}

/// Replaces the whole text of the editor, as the owner does when he types:
/// the code view sends `textChanged`.
@MainActor
func a35Type(_ editor: EditorView, _ text: String) throws {
    func search(_ view: NSView) -> NSTextView? {
        if let view = view as? NSTextView, view.string == editor.text { return view }
        for child in view.subviews {
            if let hit = search(child) { return hit }
        }
        return nil
    }
    let view = try #require(find(editor, EditorID.code).flatMap(search))
    view.insertText(text, replacementRange: NSRange(location: 0, length: (view.string as NSString).length))
}

/// Changes what the host list says, for every controller of the fixture
/// window, and draws again: as an event of the `host` stream would.
@MainActor
func a35ChangeWork(_ bench: A35Bench, _ change: (inout WorkState) -> Void) {
    var hosts = bench.review.hosts()
    for index in hosts.indices where hosts[index].chip.id == Fixture.workHostID { change(&hosts[index].work) }
    let fixed = hosts
    bench.window.work.hosts = { fixed }
    bench.chat.hosts = { fixed }
    bench.review.hosts = { fixed }
    bench.window.work.changed()
    bench.layout()
}
