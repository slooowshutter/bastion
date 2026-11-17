import AppKit
import Foundation
import PitwallKit
import Testing

@testable import PitwallMacUI

// The test that card A42 left out (E59 was not merged then), written by card
// E61: a chat with the agent `codex` against a real Local engine, as
// `A35EngineTests.swift` does. The program of `codex` (`agent_paths.codex`
// of `state/settings.json`) is a wrapper around the replay agent of
// `tests/codex-stream/`: a chat process plays the recording `text` with
// `--hub-ready --only-hub` (CONTRACTS-5.md 19.2), a side process (5.9) plays
// `config-read-two`. No real agent runs, and no `CODEX_HOME` is touched. It
// needs the two engine programs: `cargo build` in `engine/`.

private final class A42MemoryTokens: TokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var tokens: [String: String] = [:]

    func token(forHost hostID: String) throws -> String? { lock.withLock { tokens[hostID] } }
    func setToken(_ token: String?, forHost hostID: String) throws { lock.withLock { tokens[hostID] = token } }
}

@MainActor
private func a42Eventually(_ what: String, _ condition: @MainActor () -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(90)
    while !condition() {
        guard ContinuousClock.now < deadline else {
            Issue.record("not in 90 seconds: \(what)")
            throw CancellationError()
        }
        try await Task.sleep(for: .milliseconds(20))
    }
}

@MainActor
@Test func a42_aCodexChatOnARealEngineAnswersPong() async throws {
    let bin = repoRoot.appendingPathComponent("engine/target/debug")
    let engine = bin.appendingPathComponent("pitwalld")
    let tool = bin.appendingPathComponent("pitwall")
    try #require(FileManager.default.isExecutableFile(atPath: engine.path), "\(engine.path) is missing. Run `cargo build` in engine/ first")
    try #require(FileManager.default.isExecutableFile(atPath: tool.path), "\(tool.path) is missing. Run `cargo build` in engine/ first")
    // The real path, and a short one: the path of a Unix socket is at most 103 bytes.
    let scratch = URL(fileURLWithPath: "/private/tmp/pw-a42-\(UUID().uuidString.prefix(8).lowercased())")
    let root = scratch.appendingPathComponent("e")
    let folder = scratch.appendingPathComponent("plain")
    for made in [root.appendingPathComponent("state"), folder] {
        try FileManager.default.createDirectory(at: made, withIntermediateDirectories: true)
    }
    // A plain folder, no git: a turn makes no checkpoint.
    try Data("plain\n".utf8).write(to: folder.appendingPathComponent("notes.txt"))

    // `codex`: the replay agent. A chat process has the flag
    // `features.multi_agent=false` (5.1); a side process has not (5.9).
    let codex = scratch.appendingPathComponent("codex")
    let replay = repoRoot.appendingPathComponent("tests/codex-stream/replay_agent.py").path
    let wrapper = """
        #!/bin/sh
        for arg in "$@"; do
            if [ "$arg" = "features.multi_agent=false" ]; then
                exec python3 '\(replay)' --fixture text --hub-ready --only-hub
            fi
        done
        exec python3 '\(replay)' --fixture config-read-two

        """
    try Data(wrapper.utf8).write(to: codex)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: codex.path)
    try JSONSerialization.data(withJSONObject: ["agent_paths": ["codex": codex.path]]).write(to: root.appendingPathComponent("state/settings.json"))
    setenv("SHELL", "/bin/sh", 1)

    let suite = "pitwall.test.a42.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    let config = AppConfig(enginePath: engine, toolPath: tool, hostsFile: root.appendingPathComponent("hosts.json"), localRoot: root)
    // Card A920: the window is the dock; its views are in its title bar and dock.
    let dock = dockHost()
    let app = AppModel(config: config, tokens: A42MemoryTokens(), defaults: defaults, dock: dock)
    let content = dock.rootView
    app.chat.windowIsKey = { true }
    app.appIsActive = { true }

    do {
        try await app.start()
        try await a42Eventually("the host sent its organizations") { !app.work.sections.isEmpty }
        let hostID = try #require(app.host.model.hosts.first?.id)
        _ = try await app.work.openProject(atPath: folder.path, onHost: hostID)
        // A project of a plain folder has one workspace: the folder itself.
        try await a42Eventually("the workspace of the folder is ready") {
            app.work.sections.flatMap(\.projects).flatMap(\.rows).first?.status == .ready
        }
        let workspaceID = try #require(app.work.sections.flatMap(\.projects).flatMap(\.rows).first?.id)
        app.work.send(WorkspaceListAction.select(workspaceID: workspaceID))
        content.layoutSubtreeIfNeeded()

        // A chat of the agent `codex`, from the menu of "+".
        let chatID = try #require(await app.chat.newChat(inWorkspace: workspaceID, onHost: hostID, agent: "codex"))
        try await a42Eventually("the chat shows") { app.chat.shown?.chatID == chatID && app.chat.model?.state.chat.chatID == chatID }
        #expect(app.chat.model?.state.chat.agent == "codex")
        #expect(await app.chat.sendPrompt("Reply with the single word pong", inWorkspace: workspaceID, onHost: hostID))
        try await a42Eventually("the turn ended") {
            let state = app.chat.state
            let ended = state.entries.contains { entry in
                if case .turn(let turn) = entry.body { return turn.completed != nil }
                return false
            }
            return ended && state.sessionState == .idle && state.queue.isEmpty
        }
        content.layoutSubtreeIfNeeded()
        (find(content, ChatListID.table)?.enclosingScrollView?.superview as? ChatListView)?.applyPending()
        let words = shownText(find(content, ChatShellID.pane))
        #expect(words.contains("Reply with the single word pong"), "the list shows the prompt")
        #expect(words.contains("pong\n") || words.hasSuffix("pong") || words.contains("\npong"), "the list shows the answer of the recording: \(words)")
        // The capabilities of a Codex chat after its handshake (CONTRACTS-5.md 3.6).
        #expect(app.chat.model?.state.chat.capabilities == ["images", "model_list", "effort", "account", "limits"])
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
