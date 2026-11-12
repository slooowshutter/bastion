import AppKit
import Foundation
import PitwallKit
import Testing

@testable import PitwallMacUI

// The test of card A23 against a real Local engine: the app makes a chat,
// sends a prompt, and shows the answer. The `claude` of the engine is the
// replay agent of `tests/claude-stream` with the fixture `text`: no real
// agent runs. It needs the two engine programs: `cargo build` in `engine/`.

/// A token store in memory, so that a test never touches the Keychain.
private final class MemoryTokens: TokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var tokens: [String: String] = [:]

    func token(forHost hostID: String) throws -> String? {
        lock.withLock { tokens[hostID] }
    }

    func setToken(_ token: String?, forHost hostID: String) throws {
        lock.withLock { tokens[hostID] = token }
    }
}

/// Waits until `condition` holds. Fails after 30 seconds, with `what`.
@MainActor
private func eventually(_ what: String, _ condition: @MainActor () -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(30)
    while !condition() {
        guard ContinuousClock.now < deadline else {
            Issue.record("not in 30 seconds: \(what)")
            throw CancellationError()
        }
        try await Task.sleep(for: .milliseconds(20))
    }
}

@MainActor
@Test func a23_aChatFromTheAppAPromptAndTheAnswerOfTheAgent() async throws {
    let bin = repoRoot.appendingPathComponent("engine/target/debug")
    let engine = bin.appendingPathComponent("pitwalld")
    let tool = bin.appendingPathComponent("pitwall")
    try #require(FileManager.default.isExecutableFile(atPath: engine.path), "\(engine.path) is missing. Run `cargo build` in engine/ first")
    try #require(FileManager.default.isExecutableFile(atPath: tool.path), "\(tool.path) is missing. Run `cargo build` in engine/ first")
    // The real path: /tmp is a link. A short one: the path of a Unix socket is at most 103 bytes.
    let scratch = URL(fileURLWithPath: "/private/tmp/pw-a23-\(UUID().uuidString.prefix(8).lowercased())")
    let root = scratch.appendingPathComponent("e")
    let folder = scratch.appendingPathComponent("plain")
    for made in [root.appendingPathComponent("state"), folder] {
        try FileManager.default.createDirectory(at: made, withIntermediateDirectories: true)
    }
    // A plain folder, no git: a turn makes no checkpoint.
    try Data("plain\n".utf8).write(to: folder.appendingPathComponent("notes.txt"))
    // The stand-in for `claude`: the engine starts this and nothing else.
    let claude = scratch.appendingPathComponent("claude")
    let replay = repoRoot.appendingPathComponent("tests/claude-stream/replay_agent.py").path
    try Data("#!/bin/sh\nexec python3 '\(replay)' --fixture text \"$@\"\n".utf8).write(to: claude)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: claude.path)
    try JSONSerialization.data(withJSONObject: ["claude_path": claude.path]).write(to: root.appendingPathComponent("state/settings.json"))
    setenv("SHELL", "/bin/sh", 1)

    let suite = "pitwall.test.a23.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    let config = AppConfig(enginePath: engine, toolPath: tool, hostsFile: root.appendingPathComponent("hosts.json"), localRoot: root)
    let app = AppModel(config: config, tokens: MemoryTokens(), defaults: defaults)
    let shell = app.shell
    _ = host(shell, size: Theme.Metric.referenceSize)
    // The window of a test is never the key window: nothing is "seen" yet.
    app.chat.windowIsKey = { false }

    /// The dots that the rail showed for the workspace, in order.
    var dots: [String] = []
    var workspaceID = ""
    app.onChange = {
        guard let item = shell.model.rail.flatMap(\.items).first(where: { $0.id == workspaceID }) else { return }
        if dots.last != item.colorHex { dots.append(item.colorHex) }
    }
    func hex(_ color: NSColor) -> String {
        guard let srgb = color.usingColorSpace(.sRGB) else { return "" }
        return String(
            format: "#%02x%02x%02x", Int((srgb.redComponent * 255).rounded()), Int((srgb.greenComponent * 255).rounded()),
            Int((srgb.blueComponent * 255).rounded()))
    }

    do {
        try await app.start()
        try await eventually("the host sent its organizations") { !app.work.sections.isEmpty }
        let hostID = try #require(shell.model.hosts.first?.id)
        _ = try await app.work.openProject(atPath: folder.path, onHost: hostID)
        // A project of a plain folder has one workspace: the folder itself.
        try await eventually("the workspace of the folder is ready") {
            app.work.sections.flatMap(\.projects).flatMap(\.rows).first?.status == .ready
        }
        workspaceID = try #require(app.work.sections.flatMap(\.projects).flatMap(\.rows).first?.id)
        app.work.send(WorkspaceListAction.select(workspaceID: workspaceID))
        shell.layoutSubtreeIfNeeded()

        // No chat yet: the terminals are in the middle, and the header has "+".
        #expect(!app.chat.showsChat && find(shell, ChatShellID.pane) == nil)
        #expect(find(try #require(find(shell, ShellID.middle)), ShellID.tabBar) != nil)
        #expect(dots == [RailBuilder.colorHex(.ready)], "without a chat the dot is the one of the status")

        // "+" of the chat tabs makes a chat, and the chat fills the middle.
        #expect(press(shell, ChatTabsID.add))
        try await eventually("the chat shows") { app.chat.showsChat && app.chat.shown?.workspaceID == workspaceID }
        let chatID = try #require(app.chat.shown?.chatID)
        shell.layoutSubtreeIfNeeded()
        #expect(find(shell, ChatShellID.pane) != nil && find(shell, ChatTabsID.tab(chatID)) != nil)
        #expect(find(shell, ShellID.tabBar) == nil, "the terminals left the middle")
        #expect(defaults.string(forKey: "pitwall.chat.selected.\(workspaceID)") == chatID)
        try await eventually("the stream of the chat started") { app.chat.model?.state.chat.chatID == chatID }
        #expect(isShown(shell, ChatListID.empty))
        #expect(dots.last == hex(Theme.Color.faint), "a chat that nobody wrote in is idle")
        #expect(shownText(find(shell, ChatShellID.pane)).contains("Runs on"))

        // The owner writes a prompt and sends it.
        let text = try #require(find(shell, ComposerID.text) as? NSTextView)
        text.string = "Say that you are ready"
        text.didChangeText()
        #expect(press(shell, ComposerID.send))
        #expect(text.string.isEmpty)
        try await eventually("the turn ended") {
            let state = app.chat.state
            let ended = state.entries.contains { entry in
                if case .turn(let turn) = entry.body { return turn.completed != nil }
                return false
            }
            return ended && state.sessionState == .idle && state.queue.isEmpty
        }
        shell.layoutSubtreeIfNeeded()
        (find(shell, ChatListID.table)?.enclosingScrollView?.superview as? ChatListView)?.applyPending()

        // The rows show the message of the owner and the answer of the agent.
        let rows = ChatRows.make(app.chat.state, timeZone: .current, locale: .current)
        let user = try #require(rows.compactMap { row -> UserRow? in if case .user(let user) = row { return user } else { return nil } }.first)
        #expect(user.blocks == [.paragraph([InlineRun("Say that you are ready")])])
        let words = shownText(find(shell, ChatShellID.pane))
        #expect(words.contains("Say that you are ready"), "the list shows the prompt")
        #expect(words.contains("ready\n") || words.hasSuffix("ready") || words.contains("\nready"), "the list shows the answer of the fixture: \(words)")
        #expect(!isShown(shell, ChatListID.empty))
        try Snapshotter.png(of: shell, size: Theme.Metric.referenceSize).write(to: shotsDir.appendingPathComponent("a23-engine.png"))

        // The dot of the rail: working, then unread, because the window is not key.
        let working = hex(Theme.Color.amber), unread = hex(Theme.Color.blue), idle = hex(Theme.Color.faint)
        try await eventually("the dot says unread") { dots.last == unread }
        let after = Array(dots.drop { $0 != working })
        #expect(after.first == working && after.last == unread, "the dots were \(dots)")
        #expect((find(shell, ChatTabsID.dot(chatID)) != nil), "the tab has the unread dot")
        #expect(defaults.object(forKey: "pitwall.chat.seen.\(chatID)") == nil)

        // The owner looks at the window: the chat is seen, and the dot is idle.
        app.chat.windowIsKey = { true }
        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: shell.window)
        try await eventually("the dot says idle") { dots.last == idle }
        #expect(find(shell, ChatTabsID.dot(chatID)) == nil)
        #expect(UInt64(defaults.integer(forKey: "pitwall.chat.seen.\(chatID)")) >= app.chat.state.lastSeq && app.chat.state.lastSeq > 0)

        // A terminal that the owner opens shows in the Terminal drawer.
        let terminalID = try await app.newTerminal(onHost: hostID, workspaceID: workspaceID)
        try await eventually("the drawer shows the terminal") { shell.model.drawer == .terminal && shell.model.selectedTabID == terminalID }
        shell.layoutSubtreeIfNeeded()
        let drawer = try #require(find(shell, ShellID.drawer))
        #expect(find(drawer, ShellID.tab(terminalID)) != nil)
        #expect(find(drawer, ShellID.terminalSlot)?.subviews.first === app.surface(of: terminalID))
    } catch {
        await app.stop()
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: scratch)
        throw error
    }
    await app.stop()
    defaults.removePersistentDomain(forName: suite)
    try? FileManager.default.removeItem(at: scratch)
}
