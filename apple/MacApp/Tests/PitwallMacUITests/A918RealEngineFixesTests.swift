import AppKit
import Foundation
import PitwallKit
import Testing

@testable import PitwallMacUI

// Tests of card A918: two faults that card A918 saw on a real engine. The
// approval card of Codex shows its command as raw JSON, and a new terminal
// opened with no size prints its first prompt twice. The tests that need an
// engine start one in a temp folder, as `a918_` does (`cargo build -p
// pitwall-cli` in `engine/` first).

/// The pictures of these tests.
private let a918Shots = URL(fileURLWithPath: "/tmp/a918-shots")

/// A token store in memory, so that a test never touches the Keychain.
private final class A918Tokens: TokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var tokens: [String: String] = [:]

    func token(forHost hostID: String) throws -> String? { lock.withLock { tokens[hostID] } }
    func setToken(_ token: String?, forHost hostID: String) throws { lock.withLock { tokens[hostID] = token } }
}

/// Runs a program and waits for it. Fails the test when it ends with an error.
private func a918Run(_ program: String, _ arguments: [String], in folder: URL) throws {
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
private func a918Eventually(_ what: String, _ condition: @MainActor () -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(90)
    while !condition() {
        guard ContinuousClock.now < deadline else {
            Issue.record("not in 90 seconds: \(what)")
            throw CancellationError()
        }
        try await Task.sleep(for: .milliseconds(20))
    }
}

/// The folder of one test: a git repository with one commit, the folder of
/// its Local engine, the `codex` of the replay agent, and the names of its
/// defaults. Two apps made one after the other on the same place are the
/// app quit and started again.
private struct A918Place {
    /// The folder of this test, with its real path: `/tmp` is a link.
    let scratch = URL(fileURLWithPath: "/private/tmp/pw-a918-\(UUID().uuidString.prefix(8).lowercased())")
    let suite = "pitwall.test.a918.\(UUID().uuidString)"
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
        try a918Run("/usr/bin/git", ["init", "-q", "-b", "main"], in: repo)
        try a918Run("/usr/bin/git", ["add", "."], in: repo)
        try a918Run(
            "/usr/bin/git", ["-c", "user.name=Test", "-c", "user.email=test@example.com", "-c", "commit.gpgsign=false", "commit", "-q", "-m", "one"],
            in: repo)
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
private final class A918Rig {
    let place: A918Place
    let app: AppModel
    let dock: DockAppHost
    let style: StyleModel
    let store: DockStore
    private var projectID: String?

    init(_ place: A918Place) throws {
        let bin = repoRoot.appendingPathComponent("engine/target/debug")
        let engine = bin.appendingPathComponent("pitwalld")
        let tool = bin.appendingPathComponent("pitwall")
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
        app = AppModel(config: config, tokens: A918Tokens(), defaults: defaults, dock: dock)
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
        try await a918Eventually("the host sent its organizations") { !self.app.work.sections.isEmpty }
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
    func newWorkspace() async throws -> PWWorkspace {
        let projectID: String
        if let known = self.projectID {
            projectID = known
        } else {
            projectID = try await app.work.openProject(atPath: place.repo.path, onHost: hostID)
        }
        self.projectID = projectID
        let workspaceID = try #require(await app.work.newWorkspace(projectID: projectID, onHost: hostID))
        try await a918Eventually("the new workspace is ready and selected") {
            self.app.work.selected?.workspace.workspaceID == workspaceID && self.app.work.selected?.workspace.state == .ready
        }
        layout()
        return try #require(app.work.selected?.workspace)
    }

    /// The worktree of a workspace.
    func folder(of workspace: PWWorkspace) throws -> URL {
        let folder = place.folder(of: workspace.workspaceID)
        try #require(FileManager.default.fileExists(atPath: folder.appendingPathComponent(".git").path), "no worktree at \(folder.path)")
        return folder
    }

    /// Opens a terminal in the selected workspace with ⌘T and waits for its tab.
    func newTerminal() async throws -> String {
        let before = Set(app.host.model.tabs.map(\.id))
        app.addTab()
        try await a918Eventually("the tab of the new terminal is in the dock") {
            guard let id = self.app.host.model.tabs.map(\.id).first(where: { !before.contains($0) }) else { return false }
            return self.view.model.group(holding: "term:\(id)") != nil
        }
        layout()
        let terminalID = try #require(app.host.model.tabs.map(\.id).first { !before.contains($0) })
        try await a918Eventually("the shell shows its prompt") { self.screen(terminalID).contains("$") }
        return terminalID
    }

    /// A chat of `codex` in `workspace`, shown in its tab.
    func newChat(in workspace: PWWorkspace) async throws -> String {
        let chatID = try #require(await app.chat.newChat(inWorkspace: workspace.workspaceID, onHost: hostID, agent: "codex"))
        try await a918Eventually("the chat shows in its tab") {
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
            try FileManager.default.createDirectory(at: a918Shots, withIntermediateDirectories: true)
            try Snapshotter.png(of: root, size: root.bounds.size).write(to: a918Shots.appendingPathComponent(name))
        }
    }
}

/// The choices of the approval cards under `root`: the request and the button of each.
@MainActor
private func a918Choices(_ root: NSView) -> [(request: String, button: String, view: NSView)] {
    findAll(root, prefix: "chat.choice.").compactMap { view in
        guard let id = view.identifier?.rawValue, !view.isHiddenOrHasHiddenAncestor else { return nil }
        let rest = id.dropFirst("chat.choice.".count)
        guard let dot = rest.lastIndex(of: ".") else { return nil }
        return (String(rest[..<dot]), String(rest[rest.index(after: dot)...]), view)
    }
}

@Suite(.serialized)
@MainActor
struct A918RealEngineFixesTests {
    // MARK: The command text of an approval

    private func summary(_ box: String, title: String = "Use shell", detail: String? = nil, isCommand: Bool = false) -> ApprovalSummary {
        ApprovalSummary(title: title, box: box, boxIsCommand: isCommand, detail: detail)
    }

    /// The box of what the engine sends for a command: pretty JSON.
    private func codex(_ command: String, cwd: String = "/w", extra: [String: String] = [:]) -> String {
        let object = ["command": command, "cwd": cwd].merging(extra) { a, _ in a }
        let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        return String(decoding: data ?? Data(), as: UTF8.self)
    }

    @Test func a918_aJsonCommandAndCwdShowsTheCommandOnlyAndTheFolderOnTheDetailLine() {
        let shown = ChatBlockViews.shownSummary(summary(codex("npm run dev -- --port 3000", cwd: "/Users/someone/project"), detail: "May I?"))
        #expect(shown.box == "npm run dev -- --port 3000")
        #expect(shown.boxIsCommand)
        #expect(shown.detail == "in /Users/someone/project · May I?")
        #expect(ChatBlockViews.shownSummary(summary(codex("ls", cwd: ""))).detail == nil)
    }

    @Test func a918_aShellOfAnExactPathWithDashLcOrDashCShowsItsScript() {
        func box(_ line: String) -> String { ChatBlockViews.shownSummary(summary(codex(line))).box }
        #expect(box(#"/bin/zsh -lc "npm run dev""#) == "npm run dev")
        #expect(box(#"/bin/zsh -lc "python3 -c 'print(6*7)'""#) == "python3 -c 'print(6*7)'")
        #expect(box("/bin/bash -c 'echo \"hi\" && ls'") == #"echo "hi" && ls"#)
        #expect(box(#"/bin/sh -c "echo \"a b\"""#) == #"echo "a b""#)
        #expect(box(#"/bin/sh -c "echo \n""#) == #"echo \n"#)
    }

    @Test func a918_aShellThatIsNotAnExactKnownPathShowsTheFullCommand() {
        for line in [
            "/usr/local/bin/zsh -lc x", "zsh -lc x", "/bin/zsh -l -c x", "/bin/zsh -ilc x", "/bin/zsh -lc x y", "/bin/zsh -lc",
            "/usr/bin/env /bin/zsh -lc x", "npm run dev",
        ] {
            #expect(ChatBlockViews.shownSummary(summary(codex(line))).box == line, "\(line)")
        }
    }

    @Test func a918_aStringThatCannotBeSplitExactlyShowsRaw() {
        for line in [
            #"/bin/zsh -lc "unterminated"#, "/bin/zsh -lc 'unterminated", #"/bin/zsh -lc "echo $HOME""#, "/bin/zsh -lc \"echo `id`\"",
            "/bin/zsh -lc ls; rm x", "/bin/zsh -lc x | y", "/bin/zsh -lc \"ls\" > out", #"/bin/zsh -lc trailing\"#,
        ] {
            #expect(ChatBlockViews.shownSummary(summary(codex(line))).box == line, "\(line)")
        }
    }

    @Test func a918_aCwdOutsideTheWorkspaceShowsInFull() {
        let shown = ChatBlockViews.shownSummary(summary(codex(#"/bin/zsh -lc "make""#, cwd: "/Users/other/elsewhere/deep")))
        #expect(shown.detail == "in /Users/other/elsewhere/deep")
    }

    @Test func a918_anExtraFieldKeepsTheWholeInputOnTheCard() {
        let box = codex("ls", extra: ["sandbox": "off"])
        let shown = ChatBlockViews.shownSummary(summary(box))
        #expect(shown == summary(box), "no field is hidden: the box is the whole input")
        #expect(shown.box.contains("sandbox") && shown.box.contains("off"))
    }

    @Test func a918_anApprovalThatIsNotACodexCommandShowsItsTextAsItWas() {
        // A tool of another agent with a `command` key, a path, a plain text, a command row of the card.
        let others = [
            summary(#"{"command":"rm -rf x","tool":"danger"}"#, title: "Use other"), summary(#"{"command":"ls"}"#, title: "Use other"),
            summary(codex("ls"), title: "Run a command"), summary("plain text"), summary("{\n  \"changes\" : []\n}"),
            summary(#"{"command": 3, "cwd": "/w"}"#), summary("/Users/x/file.txt", title: "Write a file"), summary(""),
            summary(codex("ls"), isCommand: true),
        ]
        for other in others { #expect(ChatBlockViews.shownSummary(other) == other, "\(other.box)") }
    }

    // MARK: The approval's card on a real engine

    @Test func a918_theCodexApprovalCardShowsADollarAndTheCommandWithNoBrace() async throws {
        let rig = try A918Rig(try A918Place())
        try await rig.run {
            try rig.play("command-approval")
            try await rig.start()
            let workspace = try await rig.newWorkspace()
            let chatID = try await rig.newChat(in: workspace)
            let tab = try rig.chatTab(chatID)
            #expect(await rig.app.chat.sendPrompt("Run python3 -c 'print(6*7)'", inWorkspace: workspace.workspaceID, onHost: rig.hostID))
            try await a918Eventually("the approval card shows in the chat's tab") {
                _ = rig.text(of: tab)
                return a918Choices(tab).contains { $0.button == "allowOnce" }
            }
            let text = rig.text(of: tab)
            #expect(text.contains("$ python3 -c 'print(6*7)'"), "the command on one line: \(text)")
            #expect(!text.contains("{") && !text.contains("\"command\"") && !text.contains("zsh"), "no JSON, no shell: \(text)")
            // Answered, so the engine is left clean.
            let request = try #require(a918Choices(tab).first { $0.button == "deny" }?.request)
            #expect(press(tab, ChatBlockID.choice(request, "deny")))
        }
    }

    // MARK: A new terminal's first prompt

    @Test func a918_aTerminalFromThePlusOfANarrowGroupOpensAtThatGroupsSizeAndShowsItsPromptOnce() async throws {
        let rig = try A918Rig(try A918Place())
        try await rig.run {
            try await rig.start()
            let workspace = try await rig.newWorkspace()
            let chatID = try await rig.newChat(in: workspace)
            let chats = try #require(rig.view.model.group(holding: "chat:\(chatID)")).id
            let window = try #require(rig.window)

            // The chats' group made narrower: its sash with the tools dragged 240 points to the left.
            let pointer = A905Pointer(window: window)
            let room = try #require(rig.view.placement.rect(of: chats))
            let sashes = rig.view.placement.sashes
            let rightEdge: CGFloat = room.maxX
            let found = sashes.first { (sash: DockSash) -> Bool in sash.axis == .row && abs(sash.rect.minX - rightEdge) < 24 }
            let sash = try #require(found)
            let grab = CGPoint(x: sash.rect.midX, y: sash.rect.midY)
            try pointer.drag(from: grab, to: CGPoint(x: grab.x - 240, y: grab.y), in: rig.view)
            rig.layout()
            let groupView = try #require(rig.view.groupView(chats))
            let expected = try #require(groupView.terminalRoom.flatMap { SwiftTermSurface.grid(fitting: $0, webLook: true) })

            // The "+" of that group: New terminal.
            let before = Set(rig.app.host.model.tabs.map(\.id))
            let plus = groupView.plusMenu()
            var item = try #require(plus.items.first { $0.identifier == DockPlusID.newTerminal })
            if let machine = item.submenu?.items.first(where: { $0.identifier == DockPlusID.machine(rig.hostID) }) { item = machine }
            let target = try #require(item.target)
            let action = try #require(item.action)
            _ = target.perform(action, with: item)
            try await a918Eventually("the tab of the new terminal is in the chats' group") {
                guard let id = rig.app.host.model.tabs.map(\.id).first(where: { !before.contains($0) }) else { return false }
                return rig.view.model.group(holding: "term:\(id)")?.id == chats
            }
            rig.layout()
            let terminalID = try #require(rig.app.host.model.tabs.map(\.id).first { !before.contains($0) })
            let surface = try #require(rig.app.surface(of: terminalID))
            #expect(surface.window === window)
            #expect(surface.cols == expected.cols && surface.rows == expected.rows, "the tab's grid \(surface.cols)x\(surface.rows), measured \(expected)")

            #expect(expected.cols != 80, "a narrow group must differ from the default, or the test proves nothing")
            try await a918Eventually("the shell shows its prompt") { rig.screen(terminalID).contains("$") }
            // Time for a second prompt to arrive, if one would.
            try await Task.sleep(for: .seconds(1))
            let prompts = rig.screen(terminalID).split(separator: "\n", omittingEmptySubsequences: false).filter { $0.contains("$") }
            #expect(prompts.count == 1, "the first prompt shows once: \(rig.screen(terminalID))")

            // The shell sees the tab's width.
            var asked = ContinuousClock.now - .seconds(10)
            try await a918Eventually("tput cols prints \(expected.cols)") {
                if rig.screen(terminalID).contains("cols=\(expected.cols)") { return true }
                if ContinuousClock.now - asked > .seconds(1) {
                    asked = ContinuousClock.now
                    surface.onInput?(Data("echo cols=$(tput cols)\r".utf8))
                }
                return false
            }
        }
    }
}
