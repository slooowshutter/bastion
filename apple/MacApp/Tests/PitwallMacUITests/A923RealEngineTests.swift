import AppKit
import Foundation
import PitwallKit
import Testing

@testable import PitwallMacUI

// Test of card A923 on a real engine, as the tests `a917_` run one: a real
// `AppModel` with its own Local engine in a temp folder, the dock as its
// window. It needs the two engine programs: `cargo build -p pitwall-cli` in
// `engine/`. As in `a917_`, no color is checked across a wait: the window
// sets `Theme.style`, and the default goes back once it is made.

/// A token store in memory, so that a test never touches the Keychain.
private final class A923EngineTokens: TokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var tokens: [String: String] = [:]

    func token(forHost hostID: String) throws -> String? { lock.withLock { tokens[hostID] } }
    func setToken(_ token: String?, forHost hostID: String) throws { lock.withLock { tokens[hostID] = token } }
}

/// Runs a program and waits for it. Fails the test when it ends with an error.
private func a923Run(_ program: String, _ arguments: [String], in folder: URL) throws {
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

/// Waits until `condition` holds. Fails after 90 seconds, with `what`.
@MainActor
private func a923Eventually(_ what: String, _ condition: @MainActor () -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(90)
    while !condition() {
        guard ContinuousClock.now < deadline else {
            Issue.record("not in 90 seconds: \(what)")
            throw CancellationError()
        }
        try await Task.sleep(for: .milliseconds(20))
    }
}

@MainActor @Test func a923_onARealEngineASearchFindsTheTrackedFileNotTheIgnoredOneAndAClickOpensItsLine() async throws {
    // The folder of the test, with its real path: `/tmp` is a link. A short
    // root for the engine: the path of a Unix socket is at most 103 bytes.
    let scratch = URL(fileURLWithPath: "/private/tmp/pw-a923-\(UUID().uuidString.prefix(8).lowercased())")
    let suite = "pitwall.test.a923.\(UUID().uuidString)"
    let repo = scratch.appendingPathComponent("repo")
    let engineRoot = scratch.appendingPathComponent("e")
    defer {
        for name in [suite, suite + ".style"] { UserDefaults.standard.removePersistentDomain(forName: name) }
        try? FileManager.default.removeItem(at: scratch)
    }
    for folder in [repo.appendingPathComponent("src"), engineRoot.appendingPathComponent("state")] {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    try Data("one\nthe Needle is here\nthree\n".utf8).write(to: repo.appendingPathComponent("src/main.txt"))
    try Data("ignored.txt\n".utf8).write(to: repo.appendingPathComponent(".gitignore"))
    try a923Run("/usr/bin/git", ["init", "-q", "-b", "main"], in: repo)
    try a923Run("/usr/bin/git", ["add", "."], in: repo)
    try a923Run(
        "/usr/bin/git", ["-c", "user.name=Test", "-c", "user.email=test@example.com", "-c", "commit.gpgsign=false", "commit", "-q", "-m", "one"], in: repo)

    let bin = repoRoot.appendingPathComponent("engine/target/debug")
    let engine = bin.appendingPathComponent("pitwalld")
    let tool = bin.appendingPathComponent("pitwall")
    try #require(FileManager.default.isExecutableFile(atPath: engine.path), "\(engine.path) is missing. Run `cargo build` in engine/ first")
    try #require(FileManager.default.isExecutableFile(atPath: tool.path), "\(tool.path) is missing. Run `cargo build` in engine/ first")
    keepTheMainLoop()
    setenv("SHELL", "/bin/sh", 1)
    let defaults = try #require(UserDefaults(suiteName: suite))
    let style = StyleModel(defaults: try #require(UserDefaults(suiteName: suite + ".style")))
    let dock = DockAppHost(style: style, store: DockStore(directory: scratch.appendingPathComponent("dock")))
    let config = AppConfig(enginePath: engine, toolPath: tool, hostsFile: engineRoot.appendingPathComponent("hosts.json"), localRoot: engineRoot)
    let app = AppModel(config: config, tokens: A923EngineTokens(), defaults: defaults, dock: dock)
    Theme.style = Theme.defaultStyle
    app.chat.windowIsKey = { true }
    app.appIsActive = { true }
    let root = dock.controller.root
    let window = try #require(dock.window)

    do {
        try await app.start()
        try await a923Eventually("the host sent its organizations") { !app.work.sections.isEmpty }
        let hostID = try #require(app.host.model.hosts.first?.id)
        let projectID = try await app.work.openProject(atPath: repo.path, onHost: hostID)
        let workspaceID = try #require(await app.work.newWorkspace(projectID: projectID, onHost: hostID))
        try await a923Eventually("the new workspace is ready and selected") {
            app.work.selected?.workspace.workspaceID == workspaceID && app.work.selected?.workspace.state == .ready
        }
        let folder = engineRoot.appendingPathComponent("w").appendingPathComponent(workspaceID)
        try #require(FileManager.default.fileExists(atPath: folder.appendingPathComponent(".git").path), "no worktree at \(folder.path)")
        // A file that git ignores, in the worktree, with the same word.
        try Data("a Needle that git ignores\n".utf8).write(to: folder.appendingPathComponent("ignored.txt"))
        root.layoutSubtreeIfNeeded()

        // ⇧⌘F, then the word, as a person types it.
        let search = dock.search
        try await a923Eventually("the tab searches the new workspace") { search.key?.workspaceID == workspaceID }
        dock.controller.showSearch()
        root.layoutSubtreeIfNeeded()
        #expect(search.view.field.hasKeyboard)
        let editor = try #require(window.firstResponder as? NSTextView)
        for character in "needle" { editor.insertText(String(character), replacementRange: editor.selectedRange()) }
        try await a923Eventually("the tracked file is found") { search.view.model.files.map(\.path) == ["src/main.txt"] }
        root.layoutSubtreeIfNeeded()
        #expect(search.view.model.status == "1 result in 1 file")
        let line = try #require(search.view.model.files.first?.lines.first)
        #expect(line.line == 2 && line.text == "the Needle is here" && line.ranges.map { [$0.start, $0.end] } == [[4, 10]])

        // A click on the line opens its file as a tab, at that line.
        let list = search.view.list
        let point = try #require(list.point(of: "src/main.txt", line: 2))
        try A905Pointer(window: window).click(at: point, in: list)
        root.layoutSubtreeIfNeeded()
        let file = DockReviewHost.filePanelID("src/main.txt")
        try await a923Eventually("the file's tab is in front at line 2") {
            guard let editor = dock.controller.dock.panel(file)?.view as? EditorView, editor.text.contains("the Needle is here"),
                dock.controller.dock.model.group(holding: file)?.active == file
            else { return false }
            return (find(editor, EditorID.code) as? CodeView)?.cursorLine == 2
        }
    } catch {
        await app.stop()
        throw error
    }
    await app.stop()
}
