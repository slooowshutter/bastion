import AppKit
import Foundation
import PitwallKit
import Testing

@testable import PitwallMacUI

// Card A940 on a real engine: the app on its own Local engine in a temp
// folder, as the tests `a917_` start one (they need `cargo build -p
// pitwall-cli` in `engine/`). The agents `claude` and `codex` are a script
// that does nothing (`agent_paths` of `state/settings.json`), so a login
// terminal never starts a real agent of this Mac.

/// A token store in memory: no test touches the Keychain.
private final class A940EngineTokens: TokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var tokens: [String: String] = [:]
    func token(forHost hostID: String) throws -> String? { lock.withLock { tokens[hostID] } }
    func setToken(_ token: String?, forHost hostID: String) throws { lock.withLock { tokens[hostID] = token } }
}

/// Posts no notification.
private final class A940EnginePoster: NotificationPoster {
    var onOpen: (@MainActor (_ chatID: String, _ workspaceID: String) -> Void)?
    func requestPermission() {}
    func post(id: String, notification: ChatNotification) {}
}

/// Waits until `condition` holds. Fails after 90 seconds, with `what`.
@MainActor
private func a940Eventually(_ what: String, _ condition: @MainActor () -> Bool) async throws {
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
@Suite(.serialized)
struct A940RealEngineTests {
    @Test func a940_realEngine_thisMacTicksWhenTheLocalEngineIsReady() async throws {
        let bin = repoRoot.appendingPathComponent("engine/target/debug")
        let engine = bin.appendingPathComponent("pitwalld")
        let tool = bin.appendingPathComponent("pitwall")
        try #require(FileManager.default.isExecutableFile(atPath: engine.path), "\(engine.path) is missing. Run `cargo build -p pitwall-cli` in engine/ first")
        try #require(FileManager.default.isExecutableFile(atPath: tool.path), "\(tool.path) is missing. Run `cargo build -p pitwall-cli` in engine/ first")
        // A short real path: the path of a Unix socket is at most 103 bytes, and `/tmp` is a link.
        let scratch = URL(fileURLWithPath: "/private/tmp/pw-a940-\(UUID().uuidString.prefix(8).lowercased())")
        let root = scratch.appendingPathComponent("e")
        let suite = "pitwall.test.a940.engine.\(UUID().uuidString)"
        defer {
            UserDefaults.standard.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: scratch)
        }
        try FileManager.default.createDirectory(at: root.appendingPathComponent("state"), withIntermediateDirectories: true)
        let agent = scratch.appendingPathComponent("agent")
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: agent)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: agent.path)
        try JSONSerialization.data(withJSONObject: ["agent_paths": ["claude": agent.path, "codex": agent.path]])
            .write(to: root.appendingPathComponent("state/settings.json"))
        // The terminals run a plain shell, not the login shell of the person.
        setenv("SHELL", "/bin/sh", 1)

        let dock = dockHost()
        var config = AppConfig(enginePath: engine, toolPath: tool, hostsFile: root.appendingPathComponent("hosts.json"), localRoot: root)
        // As the app has it (`AppConfig.standard`).
        config.opensGetStarted = true
        let app = AppModel(config: config, tokens: A940EngineTokens(), defaults: try #require(UserDefaults(suiteName: suite)), dock: dock)
        Theme.style = Theme.defaultStyle
        app.notifier = Notifier(bundleIdentifier: nil, makePoster: { A940EnginePoster() })
        app.appIsActive = { false }
        do {
            #expect(!app.getStarted.decided, "nothing is known before the engine runs")
            try await app.start()
            try await a940Eventually("This Mac ticks in \"Where agents run\"") { app.getStarted.model.isDone(.machine) }
            #expect(app.getStarted.model.chosen?.isLocal == true && app.getStarted.model.summary(.machine) == "This Mac")
            // A first start: no workspace, so the tab is there, in front, alone in the window.
            #expect(dock.isGetStartedOpen)
            let group = try #require(dock.dockView.model.group(holding: GetStartedController.panelID))
            #expect(group.active == GetStartedController.panelID)
            #expect(dock.dockView.model.maximized == group.id)

            // "Log in" of an agent opens its login terminal, as the agent menu does.
            try await a940Eventually("codex was checked on This Mac") { app.getStarted.model.facts.tools[.codex] != .checking }
            app.getStarted.send(.logIn(.codex))
            try await a940Eventually("the login terminal of codex shows") {
                app.chat.part5.logins.values.contains { $0.agentID == "codex" && $0.isLogin }
                    && app.selectedTerminalID.map { app.chat.isAgentTerminal($0) } == true
            }
        } catch {
            await app.stop()
            throw error
        }
        await app.stop()
    }
}
