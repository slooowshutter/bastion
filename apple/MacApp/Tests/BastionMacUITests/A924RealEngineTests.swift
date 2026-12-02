import AppKit
import Foundation
import BastionKit
import Testing

@testable import BastionMacUI

// Test of card A924 on a real engine, as the tests `a917_` run one: a real
// `AppModel` with its own Local engine in a temp folder, the dock as its
// window. Two chats of one workspace side by side, a prompt in each, and
// each reply in its own pane; a chat on the screen posts no notification,
// one behind another tab does. It needs the two engine programs: `cargo
// build -p bastion-cli` in `engine/`. The agent `codex` is the replay agent
// of `tests/codex-stream/`: no real agent runs. As in `a917_`, no color is
// checked across a wait: the theme is in front only for the picture.

private let a924Shots = URL(fileURLWithPath: "/tmp/a924-shots")

/// A token store in memory, so that a test never touches the Keychain.
private final class A924Tokens: TokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var tokens: [String: String] = [:]

    func token(forHost hostID: String) throws -> String? { lock.withLock { tokens[hostID] } }
    func setToken(_ token: String?, forHost hostID: String) throws { lock.withLock { tokens[hostID] = token } }
}

/// Keeps what the notifier posts.
@MainActor
private final class A924Poster: NotificationPoster {
    var posted: [ChatNotification] = []
    var onOpen: (@MainActor (_ chatID: String, _ workspaceID: String) -> Void)?

    func requestPermission() {}
    func post(id: String, notification: ChatNotification) { posted.append(notification) }
}

/// Runs a program and waits for it. Fails the test when it ends with an error.
private func a924Run(_ program: String, _ arguments: [String], in folder: URL) throws {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: program)
    process.arguments = arguments
    process.currentDirectoryURL = folder
    let output = Pipe()
    process.standardOutput = output
    process.standardError = output
    try process.run()
    let text = String(data: output.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    process.waitUntilExit()
    try #require(process.terminationStatus == 0, "\(program) \(arguments.joined(separator: " ")): \(text)")
}

/// Waits until `condition` holds. Fails after 90 seconds and 200 looks, with `what`.
@MainActor
private func a924Eventually(_ what: String, _ condition: @MainActor () -> Bool) async throws {
    try await waitUntil(what, seconds: 90, every: .milliseconds(20), condition)
}

/// The choices of the approval cards under `root`: the request and the button of each.
@MainActor
private func a924Choices(_ root: NSView) -> [(request: String, button: String)] {
    findAll(root, prefix: "chat.choice.").compactMap { view in
        guard let id = view.identifier?.rawValue, !view.isHiddenOrHasHiddenAncestor else { return nil }
        let rest = id.dropFirst("chat.choice.".count)
        guard let dot = rest.lastIndex(of: ".") else { return nil }
        return (String(rest[..<dot]), String(rest[rest.index(after: dot)...]))
    }
}

/// The folder of the test: a git repository with one commit, the folder of
/// its Local engine, and the `codex` of the replay agent. A chat process
/// plays the recording named in `recording` when it starts, and each turn
/// after its end again (`--loop`).
private struct A924Place {
    /// The real path: `/tmp` is a link. Short: a Unix socket's path is at most 103 bytes.
    let scratch = URL(fileURLWithPath: "/private/tmp/pw-a924-\(UUID().uuidString.prefix(8).lowercased())")
    let suite = "bastion.test.a924.\(UUID().uuidString)"
    var repo: URL { scratch.appendingPathComponent("repo") }
    var engineRoot: URL { scratch.appendingPathComponent("e") }
    var recordingFile: URL { scratch.appendingPathComponent("recording") }

    init() throws {
        for folder in [repo, engineRoot.appendingPathComponent("state")] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        try Data("# repo\n".utf8).write(to: repo.appendingPathComponent("README.md"))
        try a924Run("/usr/bin/git", ["init", "-q", "-b", "main"], in: repo)
        try a924Run("/usr/bin/git", ["add", "."], in: repo)
        try a924Run(
            "/usr/bin/git", ["-c", "user.name=Test", "-c", "user.email=test@example.com", "-c", "commit.gpgsign=false", "commit", "-q", "-m", "one"],
            in: repo)
        let replay = repoRoot.appendingPathComponent("tests/codex-stream/replay_agent.py").path
        let wrapper = """
            #!/bin/sh
            name=text
            [ -f '\(recordingFile.path)' ] && name=$(cat '\(recordingFile.path)')
            for arg in "$@"; do
                if [ "$arg" = "features.multi_agent=false" ]; then
                    exec python3 '\(replay)' --fixture "$name" --hub-ready --only-hub --loop
                fi
            done
            exec python3 '\(replay)' --fixture config-read-two

            """
        let program = scratch.appendingPathComponent("codex")
        try Data(wrapper.utf8).write(to: program)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
        try JSONSerialization.data(withJSONObject: ["agent_paths": ["codex": program.path]])
            .write(to: engineRoot.appendingPathComponent("state/settings.json"))
    }

    func remove() {
        for suite in [suite, suite + ".style"] { UserDefaults.standard.removePersistentDomain(forName: suite) }
        try? FileManager.default.removeItem(at: scratch)
    }
}

@MainActor @Test func a924_onARealEngineTwoChatsSideBySideEachGetTheirAgentsReplyInTheirOwnPane() async throws {
    let bin = repoRoot.appendingPathComponent("engine/target/debug")
    let engine = bin.appendingPathComponent("bastiond")
    let tool = bin.appendingPathComponent("bastion")
    try #require(FileManager.default.isExecutableFile(atPath: engine.path), "\(engine.path) is missing. Run `cargo build` in engine/ first")
    try #require(FileManager.default.isExecutableFile(atPath: tool.path), "\(tool.path) is missing. Run `cargo build` in engine/ first")
    let place = try A924Place()
    defer { place.remove() }
    keepTheMainLoop()
    setenv("SHELL", "/bin/sh", 1)
    let defaults = try #require(UserDefaults(suiteName: place.suite))
    let style = StyleModel(defaults: try #require(UserDefaults(suiteName: place.suite + ".style")))
    let dock = DockAppHost(style: style, store: DockStore(directory: place.scratch.appendingPathComponent("dock")))
    let config = AppConfig(
        enginePath: engine, toolPath: tool, hostsFile: place.engineRoot.appendingPathComponent("hosts.json"), localRoot: place.engineRoot)
    let app = AppModel(config: config, tokens: A924Tokens(), defaults: defaults, dock: dock)
    Theme.style = Theme.defaultStyle
    // The owner looks at the window.
    app.chat.windowIsKey = { true }
    app.appIsActive = { true }
    let poster = A924Poster()
    app.notifier = Notifier(bundleIdentifier: "com.marclamy.bastion.test", makePoster: { poster })
    let root = dock.controller.root
    let view = dock.controller.dock
    let window = try #require(dock.window)
    func layout() { root.layoutSubtreeIfNeeded() }
    func pane(_ chatID: String) -> ChatPaneView? {
        (view.panel("chat:\(chatID)")?.view as? DockChatView)?.pane as? ChatPaneView
    }
    /// The text that a pane shows now, its list drawn.
    func text(of pane: ChatPaneView) -> String {
        layout()
        pane.list.applyPending()
        return shownText(pane)
    }
    /// A prompt typed into a pane's composer and sent with Return, as the owner does.
    func prompt(_ words: String, in pane: ChatPaneView) throws {
        let text = try #require(pane.composerText)
        window.makeFirstResponder(text)
        text.insertText(words, replacementRange: NSRange(location: (text.string as NSString).length, length: 0))
        let key = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "\r",
                charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
        #expect(pane.composer.handleKey(key))
        layout()
    }
    func dot(_ chatID: String) -> AgentDot? { app.chat.railDots().first { $0.id == chatID }?.dot }

    do {
        try await app.start()
        try await a924Eventually("the host sent its organizations") { !app.work.sections.isEmpty }
        let hostID = try #require(app.host.model.hosts.first?.id)
        let projectID = try await app.work.openProject(atPath: place.repo.path, onHost: hostID)
        let workspaceID = try #require(await app.work.newWorkspace(projectID: projectID, onHost: hostID))
        try await a924Eventually("the new workspace is ready and selected") {
            app.work.selected?.workspace.workspaceID == workspaceID && app.work.selected?.workspace.state == .ready
        }
        func newChat() async throws -> String {
            let chatID = try #require(await app.chat.newChat(inWorkspace: workspaceID, onHost: hostID, agent: "codex"))
            try await a924Eventually("the new chat shows in its tab") {
                layout()
                return app.chat.shown?.chatID == chatID && app.chat.model?.state.chat.chatID == chatID && pane(chatID) != nil
            }
            return chatID
        }
        let left = try await newChat()
        let right = try await newChat()

        // The second chat's tab dragged onto the right edge of the chats' group.
        let chats = try #require(view.model.group(holding: "chat:\(left)"))
        #expect(chats.tabs.contains("chat:\(right)"))
        let index = try #require(chats.tabs.firstIndex(of: "chat:\(right)"))
        let from = view.tabRects(of: chats.id)[index]
        let room = try #require(view.placement.rect(of: chats.id))
        try A905Pointer(window: window).drag(from: CGPoint(x: from.midX, y: from.midY), to: CGPoint(x: room.maxX - 24, y: room.midY), in: view)
        layout()
        try await a924Eventually("each chat in front of its own group has its pane") {
            layout()
            return pane(left) != nil && pane(right) != nil
        }
        #expect(view.model.group(holding: "chat:\(left)")?.id != view.model.group(holding: "chat:\(right)")?.id)
        let leftPane = try #require(pane(left))
        let rightPane = try #require(pane(right))
        #expect(leftPane !== rightPane && leftPane.window === window && rightPane.window === window)

        // A prompt in the left pane: its reply comes there, and only there.
        try Data("text".utf8).write(to: place.recordingFile)
        try prompt("Answer the ping", in: leftPane)
        #expect(app.chat.shown?.chatID == left)
        try await a924Eventually("the left chat's reply, and the end of its turn") { text(of: leftPane).contains("pong") && dot(left) == .idle }
        // CONTRACTS-2.md 6.7 (2 Dec 2026): the workspace is named from that first prompt, so the empty pane's "New chat
        // in <workspace>" can hold its words; the prompt and its reply never show there.
        let rightText = text(of: rightPane).replacingOccurrences(of: rightPane.list.emptyText, with: "")
        #expect(!rightText.contains("pong") && !rightText.contains("Answer the ping"))

        // A prompt in the right pane (its process plays the command that asks
        // an approval), then the keyboard back in the left one: the right
        // chat is on the screen, not in front. Its approval shows in its own
        // pane, and posts no notification.
        try Data("command-approval".utf8).write(to: place.recordingFile)
        try prompt("Run python3 -c 'print(6*7)' and tell me what it prints", in: rightPane)
        #expect(app.chat.shown?.chatID == right)
        window.makeFirstResponder(try #require(leftPane.composerText))
        #expect(app.chat.shown?.chatID == left)
        try await a924Eventually("the approval card shows in the right pane") {
            _ = text(of: rightPane)
            return a924Choices(rightPane).contains { $0.button == "allowOnce" }
        }
        #expect(a924Choices(leftPane).isEmpty)
        #expect(dot(right) == .needsYou)
        #expect(poster.posted.isEmpty, "a chat on the screen posts nothing: \(poster.posted.map(\.title))")

        // A click on its Allow answers the right chat, which is the chat in front then.
        let request = try #require(a924Choices(rightPane).first { $0.button == "allowOnce" }?.request)
        #expect(press(rightPane, ChatBlockID.choice(request, "allowOnce")))
        #expect(app.chat.shown?.chatID == right)
        try await a924Eventually("the right chat's command ran and its turn ended") {
            let reply = text(of: rightPane)
            return reply.contains("42") && dot(right) == .idle
        }
        #expect(!text(of: leftPane).contains("print(6*7)"))
        #expect(text(of: leftPane).contains("pong"))
        // Read while on the screen: no unread, no notification.
        #expect(dot(left) == .idle && dot(right) == .idle)
        #expect(poster.posted.isEmpty, "\(poster.posted.map(\.title))")
        // A picture in Graphite: the theme in front for this moment only, with no wait in it.
        do {
            Theme.style = style.tokens
            defer { Theme.style = Theme.defaultStyle }
            style.select("cursor")
            style.select("graphite")
            _ = text(of: leftPane)
            _ = text(of: rightPane)
            try FileManager.default.createDirectory(at: a924Shots, withIntermediateDirectories: true)
            try Snapshotter.png(of: root, size: root.bounds.size).write(to: a924Shots.appendingPathComponent("a924-engine-two-chats.png"))
        }

        // The left chat behind the right one, in its group: let go. A reply
        // that comes to it then is unread, and notified.
        let rightGroup = try #require(view.model.group(holding: "chat:\(right)")).id
        view.change { layout in
            layout.move("chat:\(left)", to: rightGroup, at: Int.max)
            layout.activate("chat:\(right)")
        }
        layout()
        try await a924Eventually("the left chat gave its pane up") { pane(left) == nil && app.chat.chatsOnScreen == [right] }
        let connection = try #require(app.chat.connection(hostID))
        var block = BNPromptBlock()
        block.text = "Answer the ping again"
        _ = try await connection.sendPrompt([block], to: left)
        try await a924Eventually("the left chat's second reply is unread") { dot(left) == .unread }
        try await a924Eventually("its notification") { poster.posted.contains { $0.chatID == left && $0.kind == .finished } }
        #expect(!poster.posted.contains { $0.chatID == right }, "the chat on the screen posted nothing")
    } catch {
        await app.stop()
        throw error
    }
    await app.stop()
}
