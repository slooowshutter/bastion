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
    // Card A920: the window is the dock; its views are in its title bar and dock.
    let dock = dockHost()
    let app = AppModel(config: config, tokens: MemoryTokens(), defaults: defaults, dock: dock)
    let content = dock.rootView
    // The window of a test is never the key window: nothing is "seen" yet.
    app.chat.windowIsKey = { false }

    /// The dots that the rail showed for the workspace, in order.
    var dots: [String] = []
    var workspaceID = ""
    app.onChange = {
        guard let item = app.host.model.rail.flatMap(\.items).first(where: { $0.id == workspaceID }) else { return }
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
        let hostID = try #require(app.host.model.hosts.first?.id)
        _ = try await app.work.openProject(atPath: folder.path, onHost: hostID)
        // A project of a plain folder has one workspace: the folder itself.
        try await eventually("the workspace of the folder is ready") {
            app.work.sections.flatMap(\.projects).flatMap(\.rows).first?.status == .ready
        }
        workspaceID = try #require(app.work.sections.flatMap(\.projects).flatMap(\.rows).first?.id)
        app.work.send(WorkspaceListAction.select(workspaceID: workspaceID))
        content.layoutSubtreeIfNeeded()

        // No chat yet.
        #expect(!app.chat.showsChat && find(content, ChatShellID.pane) == nil)
        #expect(dots == [RailBuilder.colorHex(.ready)], "without a chat the dot is the one of the status")

        // New Chat (cmd-N, the dock's "+"; design 15's "+" of its chat tabs) makes a chat, in a tab of its own.
        _ = await app.chat.newChat(inWorkspace: workspaceID, onHost: hostID)
        try await eventually("the chat shows") { app.chat.showsChat && app.chat.shown?.workspaceID == workspaceID }
        let chatID = try #require(app.chat.shown?.chatID)
        content.layoutSubtreeIfNeeded()
        #expect(find(content, ChatShellID.pane) != nil && dock.dockView.panel("chat:\(chatID)") != nil)
        #expect(defaults.string(forKey: "pitwall.chat.selected.\(workspaceID)") == chatID)
        try await eventually("the stream of the chat started") { app.chat.model?.state.chat.chatID == chatID }
        #expect(isShown(content, ChatListID.empty))
        #expect(dots.last == hex(Theme.Color.faint), "a chat that nobody wrote in is idle")
        #expect(shownText(find(content, ChatShellID.pane)).contains("Runs on"))

        // The owner writes a prompt and sends it.
        let text = try #require(find(content, ComposerID.text) as? NSTextView)
        text.string = "Say that you are ready"
        text.didChangeText()
        #expect(press(content, ComposerID.send))
        #expect(text.string.isEmpty)
        try await eventually("the turn ended") {
            let state = app.chat.state
            let ended = state.entries.contains { entry in
                if case .turn(let turn) = entry.body { return turn.completed != nil }
                return false
            }
            return ended && state.sessionState == .idle && state.queue.isEmpty
        }
        content.layoutSubtreeIfNeeded()
        (find(content, ChatListID.table)?.enclosingScrollView?.superview as? ChatListView)?.applyPending()

        // The rows show the message of the owner and the answer of the agent.
        let rows = ChatRows.make(app.chat.state, timeZone: .current, locale: .current)
        let user = try #require(rows.compactMap { row -> UserRow? in if case .user(let user) = row { return user } else { return nil } }.first)
        #expect(user.blocks == [.paragraph([InlineRun("Say that you are ready")])])
        let words = shownText(find(content, ChatShellID.pane))
        #expect(words.contains("Say that you are ready"), "the list shows the prompt")
        #expect(words.contains("ready\n") || words.hasSuffix("ready") || words.contains("\nready"), "the list shows the answer of the fixture: \(words)")
        #expect(!isShown(content, ChatListID.empty))
        try Snapshotter.png(of: content, size: Theme.Metric.referenceSize).write(to: shotsDir.appendingPathComponent("a23-engine.png"))

        // The dot of the rail: working, then unread, because the window is not key.
        let working = hex(Theme.Color.amber), unread = hex(Theme.Color.blue), idle = hex(Theme.Color.faint)
        try await eventually("the dot says unread") { dots.last == unread }
        let after = Array(dots.drop { $0 != working })
        #expect(after.first == working && after.last == unread, "the dots were \(dots)")
        #expect(defaults.object(forKey: "pitwall.chat.seen.\(chatID)") == nil)

        // The owner looks at the window: the chat is seen, and the dot is idle.
        app.chat.windowIsKey = { true }
        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: dock.window)
        try await eventually("the dot says idle") { dots.last == idle }
        #expect(UInt64(defaults.integer(forKey: "pitwall.chat.seen.\(chatID)")) >= app.chat.state.lastSeq && app.chat.state.lastSeq > 0)

        // A terminal that the owner opens shows: its tab is in front, with its view.
        let terminalID = try await app.newTerminal(onHost: hostID, workspaceID: workspaceID)
        let tab = "term:\(terminalID)"
        try await eventually("the tab shows the terminal") {
            app.host.model.selectedTabID == terminalID && dock.dockView.model.group(holding: tab)?.active == tab
        }
        content.layoutSubtreeIfNeeded()
        let surface = try #require(app.surface(of: terminalID))
        #expect(surface.isDescendant(of: try #require(dock.panelView(tab))) && surface.window === dock.window)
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
