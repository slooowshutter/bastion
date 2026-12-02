import AppKit
import Foundation
import BastionKit
import Testing

@testable import BastionMacUI

// Tests of card A911: the dock as the window of a real `AppModel`, on its own
// Local engine in a temp folder, as the tests `a16_` and `a42_` start one.
// They need the two engine programs: `cargo build -p bastion-cli` in `engine/`.
//
// These tests check no color. `Theme.style` is a global that a dock window
// sets; other tests of this package run on the main actor while these wait
// for the engine, and those of design 15 check its colors. So each test puts
// design 15's colors back in `Theme` once its dock window is made.

/// A token store in memory, so that a test never touches the Keychain.
private final class A911Tokens: TokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var tokens: [String: String] = [:]

    func token(forHost hostID: String) throws -> String? { lock.withLock { tokens[hostID] } }
    func setToken(_ token: String?, forHost hostID: String) throws { lock.withLock { tokens[hostID] = token } }
}

/// Runs a program and waits for it. Fails the test when it ends with an error.
private func a911Run(_ program: String, _ arguments: [String], in folder: URL) throws {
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
private func a911Eventually(_ what: String, _ condition: @MainActor () -> Bool) async throws {
    try await waitUntil(what, seconds: 90, every: .milliseconds(20), condition)
}

/// One app on its own Local engine with the dock as its window, a git
/// repository with one commit, and a plain folder.
@MainActor
private final class DockRig {
    let app: AppModel
    let dock: DockAppHost
    let style: StyleModel
    let store: DockStore
    /// The folder of this test, with its real path: `/tmp` is a link.
    let scratch: URL
    let repo: URL
    let plain: URL
    private let suites: [String]
    /// The project of the repository, once it was added.
    private var projectID: String?

    /// `codex`: the agent `codex` is the replay agent of `tests/codex-stream/`
    /// with the recording `text`, as in `a42_`.
    init(codex: Bool = false) throws {
        let bin = repoRoot.appendingPathComponent("engine/target/debug")
        let engine = bin.appendingPathComponent("bastiond")
        let tool = bin.appendingPathComponent("bastion")
        try #require(FileManager.default.isExecutableFile(atPath: engine.path), "\(engine.path) is missing. Run `cargo build` in engine/ first")
        try #require(FileManager.default.isExecutableFile(atPath: tool.path), "\(tool.path) is missing. Run `cargo build` in engine/ first")
        scratch = URL(fileURLWithPath: "/private/tmp/pw-a911-\(UUID().uuidString.prefix(8).lowercased())")
        repo = scratch.appendingPathComponent("repo")
        plain = scratch.appendingPathComponent("plain")
        // A short root: the path of a Unix socket is at most 103 bytes.
        let root = scratch.appendingPathComponent("e")
        for folder in [repo, plain, root.appendingPathComponent("state")] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        try Data("# repo\n".utf8).write(to: repo.appendingPathComponent("README.md"))
        try Data("plain\n".utf8).write(to: plain.appendingPathComponent("notes.txt"))
        try a911Run("/usr/bin/git", ["init", "-q", "-b", "main"], in: repo)
        try a911Run("/usr/bin/git", ["add", "."], in: repo)
        try a911Run(
            "/usr/bin/git", ["-c", "user.name=Test", "-c", "user.email=test@example.com", "-c", "commit.gpgsign=false", "commit", "-q", "-m", "one"],
            in: repo)
        if codex {
            let program = scratch.appendingPathComponent("codex")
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
            try Data(wrapper.utf8).write(to: program)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
            try JSONSerialization.data(withJSONObject: ["agent_paths": ["codex": program.path]])
                .write(to: root.appendingPathComponent("state/settings.json"))
        }
        // The terminals run a plain shell, not the login shell of the person.
        setenv("SHELL", "/bin/sh", 1)
        let suite = "bastion.test.a911.\(UUID().uuidString)"
        suites = [suite, suite + ".style"]
        let defaults = try #require(UserDefaults(suiteName: suite))
        let styleDefaults = try #require(UserDefaults(suiteName: suite + ".style"))
        store = DockStore(directory: scratch.appendingPathComponent("dock"))
        style = StyleModel(defaults: styleDefaults)
        dock = DockAppHost(style: style, store: store)
        Theme.style = Theme.defaultStyle
        let config = AppConfig(enginePath: engine, toolPath: tool, hostsFile: root.appendingPathComponent("hosts.json"), localRoot: root)
        app = AppModel(config: config, tokens: A911Tokens(), defaults: defaults, dock: dock)
        app.chat.windowIsKey = { true }
        app.appIsActive = { true }
        layout()
    }

    var root: DockRootView { dock.controller.root }
    var view: DockView { dock.controller.dock }
    var hostID: String { app.host.model.hosts.first?.id ?? "" }

    func layout() {
        root.layoutSubtreeIfNeeded()
    }

    func start() async throws {
        try await app.start()
        try await a911Eventually("the host sent its organizations") { !self.app.work.sections.isEmpty }
    }

    func stop() async {
        await app.stop()
        for suite in suites { UserDefaults.standard.removePersistentDomain(forName: suite) }
        try? FileManager.default.removeItem(at: scratch)
    }

    /// A new workspace in the project of the repository (added the first
    /// time), ready and selected.
    func newWorkspace() async throws -> BNWorkspace {
        let projectID: String
        if let known = self.projectID {
            projectID = known
        } else {
            projectID = try await app.work.openProject(atPath: repo.path, onHost: hostID)
        }
        self.projectID = projectID
        let workspaceID = try #require(await app.work.newWorkspace(projectID: projectID, onHost: hostID))
        try await a911Eventually("the new workspace is ready and selected") {
            self.app.work.selected?.workspace.workspaceID == workspaceID && self.app.work.selected?.workspace.state == .ready
        }
        layout()
        return try #require(app.work.selected?.workspace)
    }

    /// Opens a terminal with "New Terminal" (design 15's "+") and waits for its tab.
    func newTerminal() async throws -> String {
        let before = Set(app.host.model.tabs.map(\.id))
        app.addTab()
        try await a911Eventually("the tab of the new terminal is in the dock") {
            guard let id = self.app.host.model.tabs.map(\.id).first(where: { !before.contains($0) }) else { return false }
            return self.view.model.group(holding: "term:\(id)") != nil
        }
        layout()
        return try #require(app.host.model.tabs.map(\.id).first { !before.contains($0) })
    }

    /// The view of the tab of a terminal.
    func tab(_ terminalID: String) -> DockSurfaceView? {
        view.panel("term:\(terminalID)")?.view as? DockSurfaceView
    }

    func screen(_ terminalID: String) -> String {
        app.surface(of: terminalID)?.screenLines().joined(separator: "\n") ?? ""
    }
}

@MainActor
@Test func a911_theDockOnARealAppShowsTheWorkspaceAndATerminalWithItsPrompt() async throws {
    let rig = try DockRig()
    do {
        try await rig.start()
        // Before any workspace: the tabs of the tools and the list, no chat, no terminal.
        #expect(rig.view.model.groups.map(\.tabs) == [["workspaces"], ["changes", "files", "checks", "search"]])
        #expect(rig.view.closedPanels.map(\.id) == ["tools"], "Tools is a tab that the \"+\" lists")

        let workspace = try await rig.newWorkspace()
        // The Workspaces tab lists the workspace, selected.
        #expect(rig.view.model.group(holding: "workspaces")?.active == "workspaces")
        #expect(find(rig.dock.workShell.view, WorkID.row(workspace.workspaceID)) != nil, "the list in the tab has the workspace")
        #expect(rig.dock.workShell.view.list?.window === rig.dock.window)
        // The title bar names it and its branch, with the host chip of the Local engine.
        #expect(!workspace.name.isEmpty && !workspace.branch.isEmpty)
        #expect(rig.root.title == workspace.name && rig.root.branch == workspace.branch && rig.root.isBranch)
        #expect(rig.dock.window?.title == workspace.name)
        #expect(rig.root.hostChip.host?.id == rig.hostID && !rig.root.hostChip.isHidden)

        // A terminal: a tab `term:<id>` that holds its own surface, in the window.
        let terminalID = try await rig.newTerminal()
        #expect(rig.app.selectedTerminalID == terminalID)
        let tab = try #require(rig.tab(terminalID))
        let surface = try #require(rig.app.surface(of: terminalID))
        #expect(tab.surface === surface && surface.window === rig.dock.window)
        #expect(rig.view.model.group(holding: "term:\(terminalID)")?.active == "term:\(terminalID)")
        try await a911Eventually("the screen shows the prompt of the shell") { rig.screen(terminalID).contains("$") }
        surface.onInput?(Data("echo a911-$BASTION_WORKSPACE-end\r".utf8))
        try await a911Eventually("the shell printed the name of the workspace") { rig.screen(terminalID).contains("a911-\(workspace.name)-end") }

        // No layout was saved for the workspace: it got the standard one,
        // with the terminals in the middle while it has no chat, and saves
        // each change from now on.
        // CONTRACTS-17.md 3.3 and 4.3 rule 4: the workspace's Setup terminal shares the middle, behind the test's terminal.
        let setup = try #require(rig.app.host.model.tabs.first { $0.title == "Setup" }?.id)
        #expect(rig.view.model.groups.map(\.tabs) == [["workspaces"], ["term:\(setup)", "term:\(terminalID)"], ["changes", "files", "checks", "search"]])
        #expect(rig.store.load(workspace: workspace.workspaceID)?.panels.contains("term:\(terminalID)") == true)

        // A sheet covers the dock window: "Add a project" of the list.
        #expect(press(rig.root, WorkID.addProject))
        let sheet = try #require(rig.dock.shownSheet)
        #expect(sheet.superview === rig.root && sheet.frame == rig.root.bounds)
        #expect(press(rig.root, AddProjectID.cancel))
        #expect(rig.dock.shownSheet == nil && sheet.superview == nil)
    } catch {
        await rig.stop()
        throw error
    }
    await rig.stop()
}

@MainActor
@Test func a911_aSecondTerminalIsASecondTabAndClosingATabClosesItsTerminal() async throws {
    let rig = try DockRig()
    do {
        try await rig.start()
        let workspace = try await rig.newWorkspace()
        // CONTRACTS-17.md 3.3 and 4.3 rule 4: the new workspace has its Setup terminal, with its tab, before any other.
        let setupID = try #require(rig.app.host.model.tabs.first { $0.title == "Setup" }?.id)
        let setup = "term:\(setupID)"
        let first = try await rig.newTerminal()
        let second = try await rig.newTerminal()
        let (one, two) = ("term:\(first)", "term:\(second)")
        // The second joins the first's group, in front: the model selected it.
        let group = try #require(rig.view.model.group(holding: one))
        // CONTRACTS-17.md 3.3: the Setup tab is the first of the terminals' group.
        #expect(group.tabs == [setup, one, two] && group.active == two)
        #expect(rig.app.selectedTerminalID == second)

        // Dragged beside the first, both are in front, each with its own surface.
        rig.view.change(using: two) { $0.move(two, to: group.id, edge: .right) }
        rig.layout()
        let firstSurface = try #require(rig.app.surface(of: first))
        let secondSurface = try #require(rig.app.surface(of: second))
        #expect(firstSurface !== secondSurface)
        #expect(rig.tab(first)?.surface === firstSurface && rig.tab(second)?.surface === secondSurface)
        #expect(secondSurface.window === rig.dock.window)

        // A tab used in the dock selects its terminal in the model.
        rig.view.change(using: one) { $0.activate(one) }
        #expect(rig.app.selectedTerminalID == first)
        // CONTRACTS-17.md 3.3: the Setup tab shares the first's group, so both terminals are in front once the first is used.
        #expect(firstSurface.window === rig.dock.window && secondSurface.window === rig.dock.window)

        // Closing the first tab (its "x") closes its terminal on the host.
        rig.view.change { $0.close(one) }
        // CONTRACTS-17.md 3.3: the workspace's Setup terminal stays.
        try await a911Eventually("the host closed the first terminal") {
            rig.app.host.model.tabs.map(\.id) == [setupID, second] && rig.view.panel(one) == nil
        }
        #expect(rig.app.selectedTerminalID == second)
        #expect(rig.view.model.panels.contains(two) && !rig.view.model.panels.contains(one))
        #expect(rig.view.closedPanels.map(\.id) == ["tools"], "the closed terminal is gone, not listed by \"+\"")
        var saved = try #require(rig.store.load(workspace: workspace.workspaceID))
        #expect(saved.panels.contains(two) && !saved.panels.contains(one))

        // Checks dragged beside the terminal: the layout of this workspace is no standard one now.
        let terminals = try #require(rig.view.model.group(holding: two)?.id)
        rig.view.change(using: "checks") { $0.move("checks", to: terminals, at: Int.max) }
        saved = try #require(rig.store.load(workspace: workspace.workspaceID))
        // CONTRACTS-17.md 3.3: the Setup tab keeps the group that the first left.
        #expect(saved.groups.map(\.tabs) == [["workspaces"], [setup], [two, "checks"], ["changes", "files", "search"]])
        // Another workspace has its own layout: the standard one, with none of the first's terminals.
        let other = try await rig.newWorkspace()
        #expect(rig.root.title == other.name)
        // CONTRACTS-17.md 3.3 and 4.3 rule 4: the other's own Setup terminal takes the middle of its standard layout.
        let otherSetup = try #require(rig.app.host.model.tabs.first { $0.title == "Setup" }?.id)
        #expect(otherSetup != setupID)
        #expect(rig.view.model.groups.map(\.tabs) == [["workspaces"], ["term:\(otherSetup)"], ["changes", "files", "checks", "search"]])
        #expect(rig.view.panel(two) == nil)
        // Back in the first (a click in the list): its saved layout, its terminal in its tab.
        #expect(press(rig.root, WorkID.row(workspace.workspaceID)))
        rig.layout()
        #expect(rig.root.title == workspace.name)
        #expect(rig.view.model.groups.map(\.tabs) == saved.groups.map(\.tabs))
        #expect(rig.app.selectedTerminalID == second && rig.tab(second)?.surface === secondSurface)
        #expect(secondSurface.window === rig.dock.window)
    } catch {
        await rig.stop()
        throw error
    }
    await rig.stop()
}

@MainActor
@Test func a911_theCodexSampleChatAnswersInItsTab() async throws {
    let rig = try DockRig(codex: true)
    do {
        try await rig.start()
        let hostID = rig.hostID
        _ = try await rig.app.work.openProject(atPath: rig.plain.path, onHost: hostID)
        // A project of a plain folder has one workspace: the folder itself.
        try await a911Eventually("the workspace of the folder is ready") {
            rig.app.work.sections.flatMap(\.projects).flatMap(\.rows).first?.status == .ready
        }
        let workspaceID = try #require(rig.app.work.sections.flatMap(\.projects).flatMap(\.rows).first?.id)
        // The person picks it in the Workspaces tab.
        rig.layout()
        #expect(press(rig.root, WorkID.row(workspaceID)))
        #expect(rig.app.work.selected?.workspace.workspaceID == workspaceID)
        #expect(rig.app.work.isListOpen, "the list stays in its tab")

        let chatID = try #require(await rig.app.chat.newChat(inWorkspace: workspaceID, onHost: hostID, agent: "codex"))
        try await a911Eventually("the chat shows") { rig.app.chat.shown?.chatID == chatID && rig.app.chat.model?.state.chat.chatID == chatID }
        rig.layout()
        // Its tab, in front in the middle, holds the chat's one pane.
        let panel = try #require(rig.view.panel("chat:\(chatID)"))
        let tab = try #require(panel.view as? DockChatView)
        #expect(tab.pane === rig.app.chat.pane && tab.window === rig.dock.window)
        #expect(rig.view.model.groups.map(\.tabs) == [["workspaces"], ["chat:\(chatID)"], ["changes", "files", "checks", "search"]])

        #expect(await rig.app.chat.sendPrompt("Reply with the single word pong", inWorkspace: workspaceID, onHost: hostID))
        try await a911Eventually("the turn ended") {
            let state = rig.app.chat.state
            let ended = state.entries.contains { entry in
                if case .turn(let turn) = entry.body { return turn.completed != nil }
                return false
            }
            return ended && state.sessionState == .idle && state.queue.isEmpty
        }
        rig.layout()
        (find(tab, ChatListID.table)?.enclosingScrollView?.superview as? ChatListView)?.applyPending()
        let words = shownText(tab)
        #expect(words.contains("Reply with the single word pong"), "the tab shows the prompt")
        #expect(words.contains("pong\n") || words.hasSuffix("pong") || words.contains("\npong"), "the tab shows the answer: \(words)")

        // A picture for the review, in Graphite: the theme's colors for this
        // moment only, with no wait before they go again.
        rig.style.select("cursor")
        rig.style.select("graphite")
        rig.layout()
        try Snapshotter.png(of: rig.root, size: rig.root.bounds.size).write(to: shotsDir.appendingPathComponent("a911-chat.png"))
        Theme.style = Theme.defaultStyle
    } catch {
        await rig.stop()
        throw error
    }
    await rig.stop()
}

/// Toggle Terminal (⌘J): a workspace with no terminal opens one, with the
/// keyboard; again, the keyboard goes back to the chat's composer; again, to
/// the terminal, not a second one.
@MainActor
@Test func a911_toggleTerminalOpensATerminalThenMovesTheKeyboardBetweenItAndTheChat() async throws {
    let rig = try DockRig(codex: true)
    do {
        try await rig.start()
        let hostID = rig.hostID
        _ = try await rig.app.work.openProject(atPath: rig.plain.path, onHost: hostID)
        try await a911Eventually("the workspace of the folder is ready") {
            rig.app.work.sections.flatMap(\.projects).flatMap(\.rows).first?.status == .ready
        }
        let workspaceID = try #require(rig.app.work.sections.flatMap(\.projects).flatMap(\.rows).first?.id)
        rig.layout()
        #expect(press(rig.root, WorkID.row(workspaceID)))
        let chatID = try #require(await rig.app.chat.newChat(inWorkspace: workspaceID, onHost: hostID, agent: "codex"))
        try await a911Eventually("the chat shows") { rig.app.chat.shown?.chatID == chatID && rig.app.chat.model?.state.chat.chatID == chatID }
        rig.layout()
        let window = try #require(rig.dock.window)
        let composer = try #require(rig.app.chat.pane.composerText)
        #expect(rig.app.host.model.tabs.isEmpty, "the folder's workspace has no terminal")

        rig.app.toggleTerminal()
        try await a911Eventually("a terminal opened") { rig.app.host.model.tabs.count == 1 }
        rig.layout()
        let terminalID = try #require(rig.app.selectedTerminalID)
        let surface = try #require(rig.app.surface(of: terminalID))
        func inTerminal() -> Bool { (window.firstResponder as? NSView)?.isDescendant(of: surface) == true }
        try await a911Eventually("the terminal has the keyboard") { inTerminal() }

        rig.app.toggleTerminal()
        #expect(window.firstResponder === composer, "back to the chat")
        rig.app.toggleTerminal()
        #expect(inTerminal(), "back to the terminal")
        #expect(rig.app.host.model.tabs.map(\.id) == [terminalID], "no second terminal")
    } catch {
        await rig.stop()
        throw error
    }
    await rig.stop()
}
