import AppKit
import Foundation
import PitwallKit
import Testing

@testable import PitwallMacUI

// Tests of card A9 (lead): the real mode of the app, against a real Local
// engine. They need the two engine programs: `cargo build` in `engine/`.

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

private func appConfig() throws -> AppConfig {
    let bin = repoRoot.appendingPathComponent("engine/target/debug")
    let engine = bin.appendingPathComponent("pitwalld")
    let tool = bin.appendingPathComponent("pitwall")
    try #require(FileManager.default.isExecutableFile(atPath: engine.path), "\(engine.path) is missing. Run `cargo build` in engine/ first")
    try #require(FileManager.default.isExecutableFile(atPath: tool.path), "\(tool.path) is missing. Run `cargo build` in engine/ first")
    // A short root: the path of a Unix socket is at most 103 bytes.
    let root = URL(fileURLWithPath: "/tmp/pw-\(UUID().uuidString.prefix(8))")
    // The terminals of the tests run a plain shell, not the login shell of
    // the person with all its settings.
    setenv("SHELL", "/bin/sh", 1)
    return AppConfig(enginePath: engine, toolPath: tool, hostsFile: root.appendingPathComponent("hosts.json"), localRoot: root)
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
private func screen(_ surface: SwiftTermSurface) -> String {
    surface.screenLines().joined(separator: "\n")
}

@MainActor
@Test func a09_theAppShowsALiveShellAndSurvivesARestartOfTheEngine() async throws {
    let config = try appConfig()
    defer { try? FileManager.default.removeItem(at: config.localRoot) }
    let app = AppModel(config: config, tokens: MemoryTokens(), dock: dockHost())
    var statuses: [TerminalTab.Status] = []
    app.onChange = { statuses.append(contentsOf: app.host.model.tabs.map(\.status)) }
    try await app.start()

    // One machine, in the title bar, and no tab yet.
    let model = app.host.model
    #expect(model.hosts.map(\.name) == ["This Mac"])
    #expect(model.tabs.isEmpty)
    let hostID = try #require(model.hosts.first?.id)
    #expect(model.headerHostID == hostID)

    // A new terminal: its tab is selected, live, and its view is in the window.
    let id = try await app.newTerminal(onHost: hostID, folder: "/tmp")
    try await eventually("the tab of the new terminal is live") {
        app.host.model.tabs.map(\.id) == [id] && app.host.model.tabs[0].status == .live
    }
    #expect(app.host.model.selectedTabID == id)
    #expect(app.host.model.subtitle == "/tmp")
    let surface = try #require(app.surface(of: id))
    // Card A920: the window is the dock. The selected tab is in front, its view on the screen.
    #expect(surface.window != nil, "the view of the selected tab is in its tab, in front")

    // Keys go to the shell, and its output comes back to the view.
    surface.onInput?(Data("echo app-$((40+2))\r".utf8))
    try await eventually("the output of the command is on the screen") { screen(surface).contains("app-42") }

    // Paste and copy, with a pasteboard of this test only: the one of the
    // person is not touched.
    let board = NSPasteboard(name: NSPasteboard.Name("dev.pitwall.tests.\(UUID().uuidString)"))
    defer { board.releaseGlobally() }
    board.clearContents()
    board.setString("echo pasted-$((5+5))\r", forType: .string)
    app.paste(from: board)
    try await eventually("the pasted command ran") { screen(surface).contains("pasted-10") }
    board.clearContents()
    #expect(!app.copySelection(to: board), "nothing is selected")
    app.selectAll()
    #expect(app.copySelection(to: board))
    #expect(board.string(forType: .string)?.contains("pasted-10") == true)

    // The engine stops and starts again. The tab says "paused" in between,
    // then the same view shows the history, the notice and a new shell.
    statuses = []
    try await app.restartLocalEngine()
    try await eventually("the terminal is live again after the restart") {
        screen(surface).contains("[host restarted]") && app.host.model.tabs.first?.status == .live
    }
    #expect(statuses.contains(.paused), "the tab was paused while the engine was away: \(statuses)")
    #expect(screen(surface).contains("app-42"), "the history is still there:\n\(screen(surface))")
    surface.onInput?(Data("echo again-$((1+1))\r".utf8))
    try await eventually("the new shell works") { screen(surface).contains("again-2") }

    // The engine ends with no word of the app, as in a crash. The app
    // starts it again by itself.
    let kill = Process()
    kill.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
    kill.arguments = ["-KILL", "-f", "pitwalld --role local --with-parent --root \(config.localRoot.path)"]
    try kill.run()
    kill.waitUntilExit()
    #expect(kill.terminationStatus == 0, "the engine of this test was found and killed")
    surface.onInput?(Data("echo typed-while-away\r".utf8))
    try await eventually("the app started the engine again after its crash") {
        screen(surface).components(separatedBy: "[host restarted]").count == 3 && app.host.model.tabs.first?.status == .live
    }
    surface.onInput?(Data("echo third-$((2+1))\r".utf8))
    try await eventually("the shell after the crash works") { screen(surface).contains("third-3") }
    #expect(!screen(surface).contains("typed-while-away"), "keys for the old process never reach the new one:\n\(screen(surface))")

    // A second terminal and a switch between the two.
    let second = try await app.newTerminal(onHost: hostID, folder: "/tmp")
    try await eventually("two tabs") { app.host.model.tabs.count == 2 && app.host.model.selectedTabID == second }
    app.selectNeighbor(1)
    #expect(app.host.model.selectedTabID == id)
    #expect(surface.window != nil && app.surface(of: second)?.window == nil)

    // Closing removes the tab and its view.
    await app.closeTerminal(id)
    try await eventually("one tab is left") { app.host.model.tabs.map(\.id) == [second] }
    #expect(app.surface(of: id) == nil)
    #expect(app.host.model.selectedTabID == second)

    await app.stop()
    #expect(!FileManager.default.fileExists(atPath: config.localRoot.appendingPathComponent("state/pitwalld.sock").path), "the engine removed its socket")
}

@MainActor
@Test func a09_aLocalEngineThatForgotThisAppGetsANewToken() async throws {
    let config = try appConfig()
    defer { try? FileManager.default.removeItem(at: config.localRoot) }
    let tokens = MemoryTokens()
    let first = AppModel(config: config, tokens: tokens, dock: dockHost())
    try await first.start()
    let hostID = try #require(first.host.model.hosts.first?.id)
    try await first.newTerminal(onHost: hostID, folder: "/tmp")
    await first.stop()
    let oldToken = try #require(try tokens.token(forHost: hostID))

    // The folder of the engine lost its devices. The app still has its token.
    try FileManager.default.removeItem(at: config.localRoot.appendingPathComponent("state/devices.json"))

    let second = AppModel(config: config, tokens: tokens, dock: dockHost())
    try await second.start()
    #expect(second.host.model.hosts.map(\.id) == [hostID], "the same machine, from the host file")
    try await eventually("the app made a new token and connected") { second.host.model.tabs.first?.status == .live }
    #expect(try tokens.token(forHost: hostID) != oldToken)
    await second.stop()
}

@Test func a09_theTokenFileOfATryIsForTheUserOnly() throws {
    let folder = URL(fileURLWithPath: "/tmp/pw-\(UUID().uuidString.prefix(8))")
    defer { try? FileManager.default.removeItem(at: folder) }
    let url = folder.appendingPathComponent("app-tokens.json")
    let store = FileTokenStore(url: url)
    #expect(try store.token(forHost: "a") == nil)
    try store.setToken("secret-one", forHost: "a")
    try store.setToken("secret-two", forHost: "b")
    try store.setToken(nil, forHost: "a")
    #expect(try store.token(forHost: "a") == nil)
    #expect(try store.token(forHost: "b") == "secret-two")
    let mode = try #require(try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber)
    #expect(mode.intValue == 0o600)
    let folderMode = try #require(try FileManager.default.attributesOfItem(atPath: folder.path)[.posixPermissions] as? NSNumber)
    #expect(folderMode.intValue == 0o700)
    // No temporary file is left beside it.
    #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["app-tokens.json"])
}

