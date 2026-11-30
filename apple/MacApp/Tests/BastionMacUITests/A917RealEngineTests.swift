import AppKit
import Foundation
import BastionKit
import Testing

@testable import BastionMacUI

// Tests of card A917: each daily path of the owner in the new window (the
// dock), on a real `AppModel` with its own Local engine in a temp folder, as
// the tests `a911_` and `a913_` start one. They need the two engine programs:
// `cargo build -p bastion-cli` in `engine/`. The agent `codex` is the replay
// agent of `tests/codex-stream/`, as in `a42_`: no real agent runs.
//
// As in `a911_`, no color is checked across a wait. `Theme.style` is a global
// that the dock window sets, and other tests of this package check design 15's
// colors on the main actor while these wait for the engine. So each test puts
// design 15's colors back once its window is made, and takes the theme again
// only for a check or a picture with no wait in it (`inTheme`).

/// The pictures of these tests, for the review.
private let a917Shots = URL(fileURLWithPath: "/tmp/a917-shots")

/// A token store in memory, so that a test never touches the Keychain.
private final class A917Tokens: TokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var tokens: [String: String] = [:]

    func token(forHost hostID: String) throws -> String? { lock.withLock { tokens[hostID] } }
    func setToken(_ token: String?, forHost hostID: String) throws { lock.withLock { tokens[hostID] = token } }
}

/// Runs a program and waits for it. Fails the test when it ends with an error.
private func a917Run(_ program: String, _ arguments: [String], in folder: URL) throws {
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
private func a917Eventually(_ what: String, _ condition: @MainActor () -> Bool) async throws {
    try await waitUntil(what, seconds: 90, every: .milliseconds(20), condition)
}

/// The text of a file, "" when it cannot be read.
private func a917Read(_ url: URL) -> String {
    (try? String(contentsOf: url, encoding: .utf8)) ?? ""
}

/// One recording of two turns for the replay agent: the turn of
/// `command-approval` (a command that asks for an approval, and after
/// `accept` runs and prints 42), then the turn of `deny` (the same command,
/// declined), on the thread of the first. The replay agent plays one
/// recording for each process and a chat is one process, so the second turn
/// must be in the recording of the first. The second request of the agent
/// gets the id 1, as a real agent counts them.
private func a917WriteApproveThenDeny(to folder: URL) throws {
    let source = repoRoot.appendingPathComponent("tests/fixtures/codex-stream")
    func read(_ name: String, _ part: String) throws -> [[String: Any]] {
        let text = try String(contentsOf: source.appendingPathComponent("\(name).\(part).jsonl"), encoding: .utf8)
        return try text.split(separator: "\n").map { line in
            try #require(try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
        }
    }
    func line(_ sent: [String: Any]) throws -> [String: Any] {
        let text = try #require(sent["line"] as? String)
        return try #require(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
    }
    func json(_ object: Any) throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: object), as: UTF8.self)
    }
    func time(_ entry: [String: Any]) -> Double { (entry["t"] as? NSNumber)?.doubleValue ?? 0 }
    /// The thread, the time and the id of the `turn/start` of a recording.
    func turn(_ sent: [[String: Any]]) throws -> (thread: String, t: Double, id: Int) {
        for entry in sent {
            let body = try line(entry)
            guard body["method"] as? String == "turn/start" else { continue }
            let thread = try #require((body["params"] as? [String: Any])?["threadId"] as? String)
            return (thread, time(entry), try #require((body["id"] as? NSNumber)?.intValue))
        }
        throw CancellationError()
    }

    var sent = try read("command-approval", "sent")
    var frames = try read("command-approval", "frames")
    let denySent = try read("deny", "sent")
    let denyFrames = try read("deny", "frames")
    let first = try turn(sent)
    let second = try turn(denySent)
    let shift = (sent + frames).map(time).max().map { $0 + 1 - second.t } ?? 0
    for entry in denySent where time(entry) >= second.t {
        var body = try line(entry)
        // The answer to the approval.
        if body["result"] != nil { body["id"] = 1 }
        var moved = entry
        moved["t"] = time(entry) + shift
        moved["line"] = try json(body).replacingOccurrences(of: second.thread, with: first.thread)
        sent.append(moved)
    }
    for entry in denyFrames where time(entry) >= second.t {
        guard var frame = entry["json"] as? [String: Any] else { continue }
        let method = frame["method"] as? String
        // Only what the turn brings: not the answer to `thread/start`, which has its time.
        if method == nil, (frame["id"] as? NSNumber)?.intValue != second.id { continue }
        if method == "thread/started" { continue }
        if method == "item/commandExecution/requestApproval" { frame["id"] = 1 }
        if method == "serverRequest/resolved", var params = frame["params"] as? [String: Any] {
            params["requestId"] = 1
            frame["params"] = params
        }
        var moved = entry
        moved["t"] = time(entry) + shift
        moved["json"] = try JSONSerialization.jsonObject(with: Data(try json(frame).replacingOccurrences(of: second.thread, with: first.thread).utf8))
        frames.append(moved)
    }
    for (part, entries) in [("sent", sent), ("frames", frames)] {
        let lines = try entries.map(json)
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: folder.appendingPathComponent("approve-deny.\(part).jsonl"))
    }
}

/// The folder of one test: a git repository with one commit, the folder of
/// its Local engine, the `codex` of the replay agent, and the names of its
/// defaults. Two apps made one after the other on the same place are the
/// app quit and started again.
private struct A917Place {
    /// The folder of this test, with its real path: `/tmp` is a link.
    let scratch = URL(fileURLWithPath: "/private/tmp/pw-a917-\(UUID().uuidString.prefix(8).lowercased())")
    let suite = "bastion.test.a917.\(UUID().uuidString)"
    var repo: URL { scratch.appendingPathComponent("repo") }
    /// A short root: the path of a Unix socket is at most 103 bytes.
    var engineRoot: URL { scratch.appendingPathComponent("e") }
    /// The recording that the next chat process of `codex` plays.
    var recordingFile: URL { scratch.appendingPathComponent("recording") }

    init() throws {
        let fixtures = scratch.appendingPathComponent("fixtures")
        for folder in [repo, engineRoot.appendingPathComponent("state"), fixtures, repo.appendingPathComponent("src")] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        try Data("# repo\n".utf8).write(to: repo.appendingPathComponent("README.md"))
        try Data("one\ntwo\nthree\n".utf8).write(to: repo.appendingPathComponent("src/main.txt"))
        try Data("a helper\n".utf8).write(to: repo.appendingPathComponent("src/helper.txt"))
        try a917Run("/usr/bin/git", ["init", "-q", "-b", "main"], in: repo)
        try a917Run("/usr/bin/git", ["add", "."], in: repo)
        try a917Run(
            "/usr/bin/git", ["-c", "user.name=Test", "-c", "user.email=test@example.com", "-c", "commit.gpgsign=false", "commit", "-q", "-m", "one"],
            in: repo)
        try a917WriteApproveThenDeny(to: fixtures)
        // `codex`: a chat process (it has the flag `features.multi_agent=false`)
        // plays the recording named in `recording` ("text" when there is none),
        // from this folder when it is there; a side process plays `config-read-two`.
        let stream = repoRoot.appendingPathComponent("tests/codex-stream")
        let replay = stream.appendingPathComponent("replay_agent.py").path
        let wrapper = """
            #!/bin/sh
            name=text
            [ -f '\(recordingFile.path)' ] && name=$(cat '\(recordingFile.path)')
            for arg in "$@"; do
                if [ "$arg" = "features.multi_agent=false" ]; then
                    if [ -f '\(fixtures.path)'/"$name".frames.jsonl ]; then
                        exec python3 -c 'import sys; sys.path.insert(0, sys.argv.pop(1)); import replay_agent; replay_agent.main(fixtures=sys.argv.pop(1))' '\(stream.path)' '\(fixtures.path)' --fixture "$name" --hub-ready --only-hub
                    fi
                    exec python3 '\(replay)' --fixture "$name" --hub-ready --only-hub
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

    /// The folder of a workspace of the repository: its worktree.
    func folder(of workspaceID: String) -> URL {
        engineRoot.appendingPathComponent("w").appendingPathComponent(workspaceID)
    }

    func remove() {
        for suite in [suite, suite + ".style"] { UserDefaults.standard.removePersistentDomain(forName: suite) }
        try? FileManager.default.removeItem(at: scratch)
    }
}

/// One app on its own Local engine with the dock as its window.
@MainActor
private final class A917Rig {
    let place: A917Place
    let app: AppModel
    let dock: DockAppHost
    let style: StyleModel
    let store: DockStore
    private var projectID: String?

    init(_ place: A917Place) throws {
        let bin = repoRoot.appendingPathComponent("engine/target/debug")
        let engine = bin.appendingPathComponent("bastiond")
        let tool = bin.appendingPathComponent("bastion")
        try #require(FileManager.default.isExecutableFile(atPath: engine.path), "\(engine.path) is missing. Run `cargo build` in engine/ first")
        try #require(FileManager.default.isExecutableFile(atPath: tool.path), "\(tool.path) is missing. Run `cargo build` in engine/ first")
        self.place = place
        // The terminals run a plain shell, not the login shell of the person.
        setenv("SHELL", "/bin/sh", 1)
        let defaults = try #require(UserDefaults(suiteName: place.suite))
        let styleDefaults = try #require(UserDefaults(suiteName: place.suite + ".style"))
        store = DockStore(directory: place.scratch.appendingPathComponent("dock"))
        style = StyleModel(defaults: styleDefaults)
        dock = DockAppHost(style: style, store: store)
        let config = AppConfig(
            enginePath: engine, toolPath: tool, hostsFile: place.engineRoot.appendingPathComponent("hosts.json"), localRoot: place.engineRoot)
        app = AppModel(config: config, tokens: A917Tokens(), defaults: defaults, dock: dock)
        Theme.style = Theme.defaultStyle
        app.chat.windowIsKey = { true }
        app.appIsActive = { true }
        // The review reads the lists again soon after a file changes on the host.
        app.review.filePollInterval = 0.2
        app.review.listPollInterval = 0.4
        layout()
    }

    var root: DockRootView { dock.controller.root }
    var view: DockView { dock.controller.dock }
    var window: NSWindow? { dock.window }
    var hostID: String { app.host.model.hosts.first?.id ?? "" }

    func layout() {
        root.layoutSubtreeIfNeeded()
    }

    /// `body` with the theme of the window in `Theme.style`, as the app has
    /// it all the time: what the person does there makes its views as the
    /// app makes them. It must not wait.
    func inTheme<T>(_ body: () throws -> T) rethrows -> T {
        Theme.style = style.tokens
        defer { Theme.style = Theme.defaultStyle }
        return try body()
    }

    func start() async throws {
        try await app.start()
        try await a917Eventually("the host sent its organizations") { !self.app.work.sections.isEmpty }
    }

    /// Ends the app as quitting does. The folder stays.
    func quit() async {
        await app.stop()
    }

    func stop() async {
        await app.stop()
        place.remove()
    }

    /// Runs `body`, and stops the app and removes its folder after it, also when it fails.
    func run(_ body: () async throws -> Void) async throws {
        do {
            try await body()
        } catch {
            await stop()
            throw error
        }
        await stop()
    }

    /// The next chat of `codex` plays this recording.
    func play(_ recording: String) throws {
        try Data(recording.utf8).write(to: place.recordingFile)
    }

    /// A new workspace in the project of the repository (added the first
    /// time), ready and selected.
    func newWorkspace() async throws -> BNWorkspace {
        let projectID: String
        if let known = self.projectID {
            projectID = known
        } else {
            projectID = try await app.work.openProject(atPath: place.repo.path, onHost: hostID)
        }
        self.projectID = projectID
        let workspaceID = try #require(await app.work.newWorkspace(projectID: projectID, onHost: hostID))
        try await a917Eventually("the new workspace is ready and selected") {
            self.app.work.selected?.workspace.workspaceID == workspaceID && self.app.work.selected?.workspace.state == .ready
        }
        layout()
        return try #require(app.work.selected?.workspace)
    }

    /// The worktree of a workspace.
    func folder(of workspace: BNWorkspace) throws -> URL {
        let folder = place.folder(of: workspace.workspaceID)
        try #require(FileManager.default.fileExists(atPath: folder.appendingPathComponent(".git").path), "no worktree at \(folder.path)")
        return folder
    }

    /// Opens a terminal in the selected workspace with ⌘T and waits for its tab.
    func newTerminal() async throws -> String {
        let before = Set(app.host.model.tabs.map(\.id))
        app.addTab()
        try await a917Eventually("the tab of the new terminal is in the dock") {
            guard let id = self.app.host.model.tabs.map(\.id).first(where: { !before.contains($0) }) else { return false }
            return self.view.model.group(holding: "term:\(id)") != nil
        }
        layout()
        let terminalID = try #require(app.host.model.tabs.map(\.id).first { !before.contains($0) })
        try await a917Eventually("the shell shows its prompt") { self.screen(terminalID).contains("$") }
        return terminalID
    }

    /// A chat of `codex` in `workspace`, shown in its tab.
    func newChat(in workspace: BNWorkspace) async throws -> String {
        let chatID = try #require(await app.chat.newChat(inWorkspace: workspace.workspaceID, onHost: hostID, agent: "codex"))
        try await a917Eventually("the chat shows in its tab") {
            self.app.chat.shown?.chatID == chatID && self.app.chat.model?.state.chat.chatID == chatID
                && self.view.model.group(holding: "chat:\(chatID)") != nil
        }
        layout()
        return chatID
    }

    /// The tab of a chat.
    func chatTab(_ chatID: String) throws -> DockChatView {
        try #require(view.panel("chat:\(chatID)")?.view as? DockChatView)
    }

    /// The text that a chat's tab shows now, its list drawn.
    func text(of tab: NSView) -> String {
        layout()
        (find(tab, ChatListID.table)?.enclosingScrollView?.superview as? ChatListView)?.applyPending()
        return shownText(tab)
    }

    /// True when `count` turns of the chat on the screen ended and it waits for the next.
    func turnsEnded(_ count: Int) -> Bool {
        let state = app.chat.state
        let ended = state.entries.filter { entry in
            if case .turn(let turn) = entry.body { return turn.completed != nil }
            return false
        }
        return ended.count >= count && state.sessionState == .idle && state.queue.isEmpty
    }

    /// The body of the tab of a drawer, as `type`.
    func body<T>(_ kind: DrawerKind, as type: T.Type) -> T? {
        dock.reviewHost.views[kind]?.body as? T
    }

    /// The tab of `panel` comes in front, as a click on it does.
    func bringForward(_ panel: String) {
        view.change(using: panel) { $0.activate(panel) }
        layout()
    }

    func screen(_ terminalID: String) -> String {
        app.surface(of: terminalID)?.screenLines().joined(separator: "\n") ?? ""
    }

    /// The groups as tabs and the tab in front of each.
    var arrangement: [[String]] {
        view.model.groups.map { [$0.active] + $0.tabs }
    }

    /// A picture of the window in Graphite, its views in the theme's
    /// colors for this moment only.
    func picture(_ name: String) throws {
        try inTheme {
            style.select("cursor")
            style.select("graphite")
            layout()
            for panel in view.panels {
                if let chat = panel.view as? DockChatView { _ = text(of: chat) }
            }
            try FileManager.default.createDirectory(at: a917Shots, withIntermediateDirectories: true)
            try Snapshotter.png(of: root, size: root.bounds.size).write(to: a917Shots.appendingPathComponent(name))
        }
    }
}

/// The text view inside a view (the code of an editor, a composer).
@MainActor
private func a917TextView(in view: NSView) -> NSTextView? {
    if let text = view as? NSTextView { return text }
    return view.subviews.lazy.compactMap(a917TextView(in:)).first
}

/// The choices of the approval cards under `root`: the request and the button of each.
@MainActor
private func a917Choices(_ root: NSView) -> [(request: String, button: String, view: NSView)] {
    findAll(root, prefix: "chat.choice.").compactMap { view in
        guard let id = view.identifier?.rawValue, !view.isHiddenOrHasHiddenAncestor else { return nil }
        let rest = id.dropFirst("chat.choice.".count)
        guard let dot = rest.lastIndex(of: ".") else { return nil }
        return (String(rest[..<dot]), String(rest[rest.index(after: dot)...]), view)
    }
}

@Suite(.serialized)
@MainActor
struct A917RealEngineTests {
    // MARK: 1. Two workspaces, switching

    @Test func a917_twoWorkspacesSwitchTheTitleTheChatsTheReviewAndTheTerminalsAndTheFirstComesBackWithItsLayout() async throws {
        let rig = try A917Rig(try A917Place())
        try await rig.run {
            try await rig.start()
            let first = try await rig.newWorkspace()
            let firstChat = try await rig.newChat(in: first)
            let firstTerminal = try await rig.newTerminal()
            // The person's own layout in the first: Checks beside its chat.
            let chats = try #require(rig.view.model.group(holding: "chat:\(firstChat)")).id
            rig.view.change(using: "checks") { $0.move("checks", to: chats, at: Int.max) }
            rig.bringForward("chat:\(firstChat)")
            let firstArrangement = rig.arrangement
            #expect(firstArrangement.contains { $0.contains("chat:\(firstChat)") && $0.contains("checks") })

            let second = try await rig.newWorkspace()
            // The second's worktree: a file changed, a file added.
            let folder = try rig.folder(of: second)
            try Data("# repo\nsecond\n".utf8).write(to: folder.appendingPathComponent("README.md"))
            try Data("only in the second\n".utf8).write(to: folder.appendingPathComponent("second.txt"))
            let secondChat = try await rig.newChat(in: second)
            let secondTerminal = try await rig.newTerminal()

            // The first, then the second, picked in the Workspaces tab.
            #expect(press(rig.root, WorkID.row(first.workspaceID)))
            rig.layout()
            #expect(rig.root.title == first.name)
            #expect(press(rig.root, WorkID.row(second.workspaceID)))
            rig.layout()
            #expect(rig.app.work.selected?.workspace.workspaceID == second.workspaceID)
            // The title bar.
            #expect(rig.root.title == second.name && rig.root.branch == second.branch && rig.root.isBranch)
            #expect(rig.window?.title == second.name)
            // The chat tabs: the second's, with its pane.
            #expect(rig.view.model.group(holding: "chat:\(secondChat)") != nil && rig.view.panel("chat:\(firstChat)") == nil)
            try await a917Eventually("the second's chat is on the screen") { rig.app.chat.shown?.chatID == secondChat }
            rig.layout()
            #expect(try rig.chatTab(secondChat).pane === rig.app.chat.pane)
            // The terminal tabs: the second's, with its surface.
            #expect(rig.view.model.group(holding: "term:\(secondTerminal)") != nil && rig.view.panel("term:\(firstTerminal)") == nil)
            #expect(rig.app.selectedTerminalID == secondTerminal)
            #expect((rig.view.panel("term:\(secondTerminal)")?.view as? DockSurfaceView)?.surface === rig.app.surface(of: secondTerminal))
            // The standard layout of a workspace with a chat: no Checks beside it.
            // CONTRACTS-17.md 3.3 and 4.3 rule 4: the second's Setup terminal is with its terminal, under the tools.
            let secondSetup = try #require(rig.app.host.model.tabs.first { $0.title == "Setup" }?.id)
            #expect(rig.view.model.groups.map(\.tabs) == [
                ["workspaces"], ["chat:\(secondChat)"], ["changes", "files", "checks", "search"], ["term:\(secondSetup)", "term:\(secondTerminal)"],
            ])
            // Changes: the second's two files, and their count on the tab.
            rig.bringForward("changes")
            try await a917Eventually("Changes lists the second's two files") {
                rig.body(.changes, as: ChangesDrawerView.self)?.model.files.map(\.path).sorted() == ["README.md", "second.txt"]
            }
            #expect(rig.view.panel("changes")?.aside == "2")
            // Files: the second's worktree.
            rig.bringForward("files")
            try await a917Eventually("Files lists the second's worktree") {
                rig.body(.files, as: FilesDrawerView.self)?.model.rows.contains { $0.id == "second.txt" } == true
            }
            // Checks: the second's branch, which has no pull request.
            rig.bringForward("checks")
            try await a917Eventually("Checks says that the branch has no pull request") {
                rig.body(.checks, as: DrawerHintView.self).map(shownText)?.contains("This branch has no pull request") == true
            }

            // The first again: its chat, its terminal and its own layout.
            #expect(press(rig.root, WorkID.row(first.workspaceID)))
            rig.layout()
            #expect(rig.root.title == first.name && rig.root.branch == first.branch)
            try await a917Eventually("the first's chat is on the screen") { rig.app.chat.shown?.chatID == firstChat }
            rig.layout()
            #expect(rig.arrangement == firstArrangement)
            #expect(rig.view.panel("chat:\(secondChat)") == nil && rig.view.panel("term:\(secondTerminal)") == nil)
            #expect(try rig.chatTab(firstChat).pane === rig.app.chat.pane)
            #expect(rig.app.selectedTerminalID == firstTerminal)
            #expect((rig.view.panel("term:\(firstTerminal)")?.view as? DockSurfaceView)?.surface === rig.app.surface(of: firstTerminal))
            // Changes and Files are the first's: nothing changed, no second.txt.
            rig.bringForward("changes")
            try await a917Eventually("Changes has no change in the first") {
                rig.body(.changes, as: ChangesDrawerView.self)?.model.emptyText.hasPrefix("No changes against") == true
            }
            #expect(rig.view.panel("changes")?.aside == nil)
            rig.bringForward("files")
            try await a917Eventually("Files lists the first's worktree") {
                guard let rows = rig.body(.files, as: FilesDrawerView.self)?.model.rows else { return false }
                return rows.contains { $0.id == "README.md" } && !rows.contains { $0.id == "second.txt" }
            }
        }
    }

    // MARK: 2. A chat with an approval

    @Test func a917_aChatAsksAnApprovalAllowRunsTheCommandAndASecondTurnDeniedShowsTheDenial() async throws {
        let rig = try A917Rig(try A917Place())
        try await rig.run {
            try rig.play("approve-deny")
            try await rig.start()
            let workspace = try await rig.newWorkspace()
            let chatID = try await rig.newChat(in: workspace)
            let tab = try rig.chatTab(chatID)

            #expect(await rig.app.chat.sendPrompt("Run python3 -c 'print(6*7)' and tell me what it prints", inWorkspace: workspace.workspaceID, onHost: rig.hostID))
            try await a917Eventually("the approval card shows in the chat's tab") {
                _ = rig.text(of: tab)
                return a917Choices(tab).contains { $0.button == "allowOnce" }
            }
            let firstRequest = try #require(a917Choices(tab).first { $0.button == "allowOnce" }?.request)
            #expect(rig.text(of: tab).contains("print(6*7)"), "the card shows the command")
            // The card in the web's look (card A912): Allow is a pill of the web's height.
            rig.inTheme {
                rig.style.select("cursor")
                rig.style.select("graphite")
                _ = rig.text(of: tab)
                let allow = find(tab, ChatBlockID.choice(firstRequest, "allowOnce"))
                #expect(allow.map { abs($0.frame.height - Theme.Chat.approvalButtonHeight) < 0.5 } == true, "Allow: \(String(describing: allow?.frame))")
            }
            try rig.picture("a917-approval-card.png")
            #expect(a917Choices(tab).contains { $0.request == firstRequest && $0.button == "deny" })

            // Allow: the command runs and the card shows its result.
            #expect(press(tab, ChatBlockID.choice(firstRequest, "allowOnce")))
            try await a917Eventually("the first turn ended") { rig.turnsEnded(1) }
            let afterAllow = rig.text(of: tab)
            #expect(a917Choices(tab).filter { $0.request == firstRequest }.isEmpty, "the card was answered: \(afterAllow)")
            #expect(afterAllow.contains("42") && afterAllow.contains("done"), "the command ran, and its output: \(afterAllow)")
            try rig.picture("a917-approval-allowed.png")

            // A second turn: the same command, denied.
            #expect(await rig.app.chat.sendPrompt("Run it once more", inWorkspace: workspace.workspaceID, onHost: rig.hostID))
            try await a917Eventually("the second approval card shows") {
                _ = rig.text(of: tab)
                return a917Choices(tab).contains { $0.request != firstRequest && $0.button == "deny" }
            }
            let secondRequest = try #require(a917Choices(tab).first { $0.request != firstRequest && $0.button == "deny" }?.request)
            #expect(press(tab, ChatBlockID.choice(secondRequest, "deny")))
            try await a917Eventually("the second turn ended") { rig.turnsEnded(2) }
            let afterDeny = rig.text(of: tab)
            #expect(a917Choices(tab).isEmpty, "no card waits: \(afterDeny)")
            #expect(afterDeny.contains("denied") && afterDeny.contains("The command was rejected before execution"), "the denial: \(afterDeny)")
            try rig.picture("a917-approval-denied.png")
        }
    }

    // MARK: 3. Changes on a real repository

    @Test func a917_changesListsAChangedAndAnAddedFileWithTheirCountsAndALineOfTheDiffOpensItsFileAtThatLine() async throws {
        let rig = try A917Rig(try A917Place())
        try await rig.run {
            try await rig.start()
            let workspace = try await rig.newWorkspace()
            _ = try await rig.newChat(in: workspace)
            let folder = try rig.folder(of: workspace)
            // README.md: one line changed, two added. notes.txt: new, three lines.
            try Data("# the repo\nsecond line\nthird line\n".utf8).write(to: folder.appendingPathComponent("README.md"))
            try Data("a\nb\nc\n".utf8).write(to: folder.appendingPathComponent("notes.txt"))
            rig.bringForward("changes")
            try await a917Eventually("Changes lists both files") {
                rig.body(.changes, as: ChangesDrawerView.self)?.model.files.count == 2
            }
            let changes = try #require(rig.body(.changes, as: ChangesDrawerView.self))
            let files = Dictionary(uniqueKeysWithValues: changes.model.files.map { ($0.path, $0) })
            #expect(files["README.md"]?.added == 3 && files["README.md"]?.removed == 1)
            #expect(files["notes.txt"]?.added == 3 && files["notes.txt"]?.removed == 0)
            #expect(rig.view.panel("changes")?.aside == "2", "the tab says 2")
            rig.layout()
            let counts = find(changes, ChangesID.counts("README.md")) as? DiffCountView
            #expect(counts?.added == 3 && counts?.removed == 1, "the row of README.md shows +3 −1")

            // The diff of README.md shows its lines.
            #expect(rig.inTheme { press(changes, ChangesID.file("README.md")) })
            try await a917Eventually("the diff of README.md is read") { !changes.model.hunks.isEmpty }
            rig.layout()
            let lines = changes.model.hunks.flatMap(\.lines)
            #expect(lines.contains { $0.kind == .removed && $0.text == "# repo" })
            #expect(lines.contains { $0.kind == .added && $0.text == "third line" && $0.newLine == 3 })
            #expect((find(changes, ChangesID.diff) as? NSTableView)?.numberOfRows == changes.model.diffRows.count)

            // A click on the line "third line" opens README.md as a tab, at line 3.
            let row = try #require(changes.model.diffRows.firstIndex { row in
                if case .line(let line, let target) = row { return line.text == "third line" && target == 3 }
                return false
            })
            rig.inTheme { changes.activateDiffRow(row) }
            rig.layout()
            let file = DockReviewHost.filePanelID("README.md")
            try await a917Eventually("the file's tab is in front with its text") {
                guard let editor = rig.view.panel(file)?.view as? EditorView, rig.view.model.group(holding: file)?.active == file else { return false }
                return editor.text.contains("third line")
            }
            let editor = try #require(rig.view.panel(file)?.view as? EditorView)
            let code = try #require(find(editor, EditorID.code) as? CodeView)
            #expect(code.cursorLine == 3, "the editor is at the line of the click")
            // Another line of the same file: the open tab goes there.
            let second = try #require(changes.model.diffRows.firstIndex { row in
                if case .line(let line, let target) = row { return line.text == "second line" && target == 2 }
                return false
            })
            rig.inTheme { changes.activateDiffRow(second) }
            rig.layout()
            #expect(rig.view.panel(file)?.view === editor && code.cursorLine == 2)
            // With the file's tab closed, a click on a line opens it again,
            // at that line once its text is read.
            rig.view.change { $0.close(file) }
            rig.layout()
            try await a917Eventually("the file's tab closed") { rig.view.panel(file) == nil }
            rig.inTheme { changes.activateDiffRow(row) }
            rig.layout()
            try await a917Eventually("the file opens again, at line 3") {
                guard let again = rig.view.panel(file)?.view as? EditorView, again !== editor, again.text.contains("third line") else { return false }
                return (find(again, EditorID.code) as? CodeView)?.cursorLine == 3 && rig.view.model.group(holding: file)?.active == file
            }
            rig.bringForward("chat:\(try #require(rig.app.chat.shown?.chatID))")
            rig.bringForward(file)
            try rig.picture("a917-changes.png")
        }
    }

    // MARK: 4. Files on a real repository

    @Test func a917_filesListsTheWorktreeFiltersOpensAFileAndASaveWritesItAndChangesCountsIt() async throws {
        let rig = try A917Rig(try A917Place())
        try await rig.run {
            try await rig.start()
            let workspace = try await rig.newWorkspace()
            let folder = try rig.folder(of: workspace)
            try Data("# repo, changed\n".utf8).write(to: folder.appendingPathComponent("README.md"))
            rig.bringForward("files")
            try await a917Eventually("Files lists the worktree, README.md changed") {
                rig.body(.files, as: FilesDrawerView.self)?.model.rows.contains { $0.id == "README.md" && $0.state == .modified } == true
            }
            let files = try #require(rig.body(.files, as: FilesDrawerView.self))
            #expect(files.model.rows.map(\.id).contains("src"), "the folder src")
            rig.layout()
            // The changed file's name in its state's color, a clean one in another.
            let changed = textColor(files, FilesID.name("README.md"))
            #expect(close(changed, Theme.Color.amber), "README.md: \(String(describing: changed))")
            #expect(!close(textColor(files, FilesID.name("src")), Theme.Color.amber))

            // The filter finds a file in a folder.
            #expect(type(files, FilesID.filter, "main"))
            #expect(files.model.rows.map(\.id) == ["src/main.txt"])
            // A click opens it as a tab.
            rig.inTheme { files.activate(row: 0) }
            rig.layout()
            let file = DockReviewHost.filePanelID("src/main.txt")
            try await a917Eventually("src/main.txt is open in its tab") {
                guard let editor = rig.view.panel(file)?.view as? EditorView, rig.view.model.group(holding: file)?.active == file else { return false }
                return editor.text == "one\ntwo\nthree\n"
            }
            let editor = try #require(rig.view.panel(file)?.view as? EditorView)
            #expect(editor.window === rig.window)
            // Edited and saved: the file on the host has the new text.
            let codeView = try #require(find(editor, EditorID.code))
            let code = try #require(a917TextView(in: codeView))
            code.string = "one\ntwo, edited\nthree\nfour\n"
            code.didChangeText()
            #expect(editor.isDirty)
            #expect(rig.inTheme { press(editor, EditorID.save) })
            let written = folder.appendingPathComponent("src/main.txt")
            try await a917Eventually("the save is written on the host") { a917Read(written) == "one\ntwo, edited\nthree\nfour\n" }
            try await a917Eventually("the editor is saved") { !editor.isDirty }
            // Changes counts it now: README.md and src/main.txt.
            try await a917Eventually("Changes counts the saved file") { rig.view.panel("changes")?.aside == "2" }
            rig.bringForward("changes")
            try await a917Eventually("Changes lists the saved file") {
                rig.body(.changes, as: ChangesDrawerView.self)?.model.files.first { $0.path == "src/main.txt" }.map { $0.added == 2 && $0.removed == 1 } == true
            }
        }
    }

    // MARK: 5. A new chat from "+", and a message

    @Test func a917_newChatFromThePlusOfTheChatsGroupAndAMessageFromItsComposerGetsTheAgentsReplyInThatTab() async throws {
        let rig = try A917Rig(try A917Place())
        try await rig.run {
            try await rig.start()
            let workspace = try await rig.newWorkspace()
            let firstChat = try await rig.newChat(in: workspace)
            let chats = try #require(rig.view.model.group(holding: "chat:\(firstChat)")).id

            let menu = try #require(rig.view.groupView(chats)).plusMenu()
            let newChat = try #require(menu.items.first { $0.identifier == DockPlusID.newChat })
            let codex = try #require(newChat.submenu?.items.first { $0.identifier == DockPlusID.agent("codex") })
            #expect(codex.isEnabled)
            let target = try #require(codex.target)
            let action = try #require(codex.action)
            _ = target.perform(action, with: codex)
            try await a917Eventually("the new chat's tab is in front in the chats' group") {
                guard let chat = rig.app.chat.chats(ofWorkspace: workspace.workspaceID, onHost: rig.hostID).first(where: { $0.chatID != firstChat }) else {
                    return false
                }
                return rig.view.model.group(chats)?.active == "chat:\(chat.chatID)" && rig.app.chat.shown?.chatID == chat.chatID
            }
            rig.layout()
            let chatID = try #require(rig.app.chat.shown?.chatID)
            #expect(rig.view.model.group(chats)?.tabs == ["chat:\(firstChat)", "chat:\(chatID)"])
            let tab = try rig.chatTab(chatID)
            try await a917Eventually("the new chat's pane is in its tab") { rig.layout(); return tab.pane === rig.app.chat.pane }

            // A message typed in its composer and sent.
            let composer = try #require(find(tab, ComposerID.text) as? NSTextView)
            composer.string = "Reply with the single word pong"
            composer.didChangeText()
            #expect(rig.inTheme { press(tab, ComposerID.send) })
            try await a917Eventually("the turn ended") { rig.turnsEnded(1) }
            let words = rig.text(of: tab)
            #expect(words.contains("Reply with the single word pong"), "the tab shows the message")
            #expect(words.contains("pong\n") || words.hasSuffix("pong") || words.contains("\npong"), "the tab shows the reply: \(words)")
            #expect(rig.app.chat.shown?.chatID == chatID && tab.pane === rig.app.chat.pane)
        }
    }

    // MARK: 6. A terminal moved and resized

    @Test func a917_aTerminalDraggedToTheChatsGroupAndMadeNarrowerGivesTheShellItsNewWidth() async throws {
        let rig = try A917Rig(try A917Place())
        try await rig.run {
            try await rig.start()
            let workspace = try await rig.newWorkspace()
            let chatID = try await rig.newChat(in: workspace)
            let terminalID = try await rig.newTerminal()
            let window = try #require(rig.window)
            let panel = "term:\(terminalID)"
            let chats = try #require(rig.view.model.group(holding: "chat:\(chatID)")).id
            #expect(rig.view.model.group(holding: panel)?.id != chats, "the terminal starts under the tools")

            // Its tab dragged into the middle of the chats' group.
            let pointer = A905Pointer(window: window)
            let tabs = rig.view.tabRects(of: try #require(rig.view.model.group(holding: panel)).id)
            let index = try #require(rig.view.model.group(holding: panel)?.tabs.firstIndex(of: panel))
            let chatsRect = try #require(rig.view.placement.rect(of: chats))
            try pointer.drag(from: CGPoint(x: tabs[index].midX, y: tabs[index].midY), to: CGPoint(x: chatsRect.midX, y: chatsRect.midY), in: rig.view)
            rig.layout()
            #expect(rig.view.model.group(chats)?.tabs == ["chat:\(chatID)", panel] && rig.view.model.group(chats)?.active == panel)
            let surface = try #require(rig.app.surface(of: terminalID))
            #expect(surface.window === window)
            let wide = surface.cols

            // The group made narrower: its sash with the tools dragged 240 points to the left.
            let room = try #require(rig.view.placement.rect(of: chats))
            let sash = try #require(rig.view.placement.sashes.first { $0.axis == .row && abs($0.rect.minX - room.maxX) < 24 })
            let grab = CGPoint(x: sash.rect.midX, y: sash.rect.midY)
            try pointer.drag(from: grab, to: CGPoint(x: grab.x - 240, y: grab.y), in: rig.view)
            rig.layout()
            let narrow = try #require(rig.view.placement.rect(of: chats))
            #expect(narrow.width < room.width - 200)
            let cols = surface.cols
            #expect(cols < wide - 10, "the grid follows the tab: \(wide) then \(cols)")

            // The shell sees the new width: `tput cols` prints it.
            var asked = ContinuousClock.now - .seconds(10)
            try await a917Eventually("tput cols prints \(cols)") {
                if rig.screen(terminalID).contains("cols=\(cols)") { return true }
                if ContinuousClock.now - asked > .seconds(1) {
                    asked = ContinuousClock.now
                    surface.onInput?(Data("echo cols=$(tput cols)\r".utf8))
                }
                return false
            }
            try rig.picture("a917-terminal-narrow.png")
        }
    }

    // MARK: 7. The window comes back

    @Test func a917_theWindowClosedAndTheAppMadeAgainBringBackTheLayoutAndTheTabInFrontOfEachGroup() async throws {
        let place = try A917Place()
        let rig = try A917Rig(place)
        var workspaceID = ""
        var chatID = ""
        var terminalID = ""
        var arrangement: [[String]] = []
        var rects: [CGRect] = []
        do {
            try await rig.start()
            let workspace = try await rig.newWorkspace()
            workspaceID = workspace.workspaceID
            chatID = try await rig.newChat(in: workspace)
            terminalID = try await rig.newTerminal()
            // A tab moved: Files beside the chat. A group resized: Workspaces 80 points wider.
            let chats = try #require(rig.view.model.group(holding: "chat:\(chatID)")).id
            rig.view.change(using: "files") { $0.move("files", to: chats, at: Int.max) }
            let workspaces = try #require(rig.view.model.group(holding: "workspaces")).id
            let left = try #require(rig.view.placement.rect(of: workspaces))
            let sash = try #require(rig.view.placement.sashes.first { $0.axis == .row && abs($0.rect.minX - left.maxX) < 24 })
            let grab = CGPoint(x: sash.rect.midX, y: sash.rect.midY)
            try A905Pointer(window: try #require(rig.window)).drag(from: grab, to: CGPoint(x: grab.x + 80, y: grab.y), in: rig.view)
            rig.layout()
            #expect(rig.view.placement.rect(of: workspaces)?.width == left.width + 80, "the group of Workspaces is wider")
            // In front: the chat in its group, Checks among the tools.
            rig.bringForward("chat:\(chatID)")
            rig.bringForward("checks")
            arrangement = rig.arrangement
            rects = rig.view.placement.groups.map(\.rect)
            #expect(arrangement.contains { $0.first == "chat:\(chatID)" && $0.contains("files") })
            #expect(arrangement.contains { $0.first == "checks" && !$0.contains("files") })
            // The window closed: the app quits (closing it quits the app).
            rig.dock.controller.close()
            await rig.quit()
        } catch {
            await rig.stop()
            throw error
        }

        // The app made again on the same engine, layouts and defaults.
        let again = try A917Rig(place)
        try await again.run {
            try await again.start()
            try await a917Eventually("the list has the workspace") { find(again.root, WorkID.row(workspaceID)) != nil || again.app.work.selected?.workspace.workspaceID == workspaceID }
            again.layout()
            if again.app.work.selected?.workspace.workspaceID != workspaceID {
                #expect(press(again.root, WorkID.row(workspaceID)))
            }
            try await a917Eventually("the workspace is selected with its chat and its terminal") {
                again.app.work.selected?.workspace.workspaceID == workspaceID && again.view.model.group(holding: "chat:\(chatID)") != nil
                    && again.view.model.group(holding: "term:\(terminalID)") != nil && again.app.chat.shown?.chatID == chatID
            }
            again.layout()
            #expect(again.arrangement == arrangement)
            #expect(again.view.placement.groups.map(\.rect) == rects)
            #expect(try again.chatTab(chatID).pane === again.app.chat.pane)
        }
    }

    // MARK: 8. Settings live

    @Test func a917_commandCommaOpensSettingsAndAThemePickedThereChangesTheDockWindowAtOnce() async throws {
        let rig = try A917Rig(try A917Place())
        try await rig.run {
            try await rig.start()
            let workspace = try await rig.newWorkspace()
            _ = try await rig.newChat(in: workspace)
            let terminalID = try await rig.newTerminal()
            let window = try #require(rig.window)

            // ⌘, of the Bastion menu, as `main.swift` makes it with the window's style.
            let item = SettingsWindowController.menuItem(style: rig.style)
            #expect(item.keyEquivalent == "," && item.keyEquivalentModifierMask == .command)
            let settings = SettingsWindowController.shared(style: rig.style)
            let settingsWindow = try #require(settings.window)
            // On the screen, but seen by no one and never in the way of the person.
            settingsWindow.alphaValue = 0
            settingsWindow.ignoresMouseEvents = true
            defer {
                settingsWindow.orderOut(nil)
                Theme.style = Theme.defaultStyle
            }
            let target = try #require(item.target)
            let action = try #require(item.action)
            _ = target.perform(action, with: item)
            #expect(settingsWindow.isVisible)

            // A theme picked there: the dock window takes it at once.
            #expect(rig.style.tokens.window != StyleTokens.of("clay").window)
            #expect(settings.model.set(.preset, to: "clay"))
            let clay = rig.style.tokens
            #expect(clay == StyleTokens.of("clay") || settings.model.headerNote == "Clay, as made")
            #expect(Theme.style == clay)
            #expect(rig.view.tokens == clay)
            #expect(window.backgroundColor == clay.window.color())
            rig.layout()
            let png = try Snapshotter.png(of: rig.root, size: rig.root.bounds.size)
            #expect(close(Snapshotter.color(in: png, at: CGPoint(x: rig.root.bounds.midX, y: 6)), clay.window.color()), "the title bar")
            let surface = try #require(rig.app.surface(of: terminalID))
            let terminal = try #require(rig.view.panel("term:\(terminalID)")?.view)
            let point = terminal.convert(CGPoint(x: 2, y: 2), to: rig.root)
            #expect(close(Snapshotter.color(in: png, at: point), clay.frame.color()), "the ground of the terminal's tab")
            #expect(surface.window === window)
            try FileManager.default.createDirectory(at: a917Shots, withIntermediateDirectories: true)
            try png.write(to: a917Shots.appendingPathComponent("a917-settings-clay.png"))
        }
    }
}
