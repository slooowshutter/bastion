import AppKit
import Foundation
import BastionKit
import Testing

@testable import BastionMacUI

// The test of card A35 against a real Local engine: a git project with an
// origin, a workspace, and the review of it in the window: the `git:`
// stream, the files, the editor and a save on the disk of the
// host, the diff, and a notification for a turn that ended while the owner
// did not look. The `claude` of the engine is the replay agent of
// `tests/claude-stream`: no real agent runs. Nothing reaches GitHub: the
// origin is a bare repository in the temp folder. It needs the two engine
// programs: `cargo build` in `engine/`.

private final class MemoryTokens: TokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var tokens: [String: String] = [:]

    func token(forHost hostID: String) throws -> String? { lock.withLock { tokens[hostID] } }
    func setToken(_ token: String?, forHost hostID: String) throws { lock.withLock { tokens[hostID] = token } }
}

/// Keeps what the notifier posts.
@MainActor
private final class FakePoster: NotificationPoster {
    var asked = 0
    var posted: [(id: String, notification: ChatNotification)] = []
    var onOpen: (@MainActor (_ chatID: String, _ workspaceID: String) -> Void)?

    func requestPermission() { asked += 1 }
    func post(id: String, notification: ChatNotification) { posted.append((id, notification)) }
}

@MainActor
private func eventually(_ what: String, _ condition: @MainActor () -> Bool) async throws {
    try await waitUntil(what, seconds: 60, every: .milliseconds(20), condition)
}

private func git(_ folder: URL, _ arguments: [String]) throws {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
    process.arguments = ["-c", "user.name=Test", "-c", "user.email=test@example.invalid", "-c", "init.defaultBranch=main", "-c", "commit.gpgsign=false"] + arguments
    process.currentDirectoryURL = folder
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    try process.run()
    process.waitUntilExit()
    try #require(process.terminationStatus == 0, "git \(arguments.joined(separator: " ")) failed")
}

@MainActor
@Test func a35_theReviewOfAWorkspaceOnARealEngine() async throws {
    let bin = repoRoot.appendingPathComponent("engine/target/debug")
    let engine = bin.appendingPathComponent("bastiond")
    let tool = bin.appendingPathComponent("bastion")
    try #require(FileManager.default.isExecutableFile(atPath: engine.path), "\(engine.path) is missing. Run `cargo build` in engine/ first")
    try #require(FileManager.default.isExecutableFile(atPath: tool.path), "\(tool.path) is missing. Run `cargo build` in engine/ first")
    // The real path, and a short one: the path of a Unix socket is at most 103 bytes.
    let scratch = URL(fileURLWithPath: "/private/tmp/pw-a35-\(UUID().uuidString.prefix(8).lowercased())")
    let root = scratch.appendingPathComponent("e")
    let repo = scratch.appendingPathComponent("alpha")
    let origin = scratch.appendingPathComponent("alpha.git")
    for made in [root.appendingPathComponent("state"), repo, origin] {
        try FileManager.default.createDirectory(at: made, withIntermediateDirectories: true)
    }
    try git(origin, ["init", "-q", "--bare"])
    try git(repo, ["init", "-q"])
    try Data("one\ntwo\n".utf8).write(to: repo.appendingPathComponent("notes.txt"))
    try FileManager.default.createDirectory(at: repo.appendingPathComponent("src"), withIntermediateDirectories: true)
    try Data("let a = 1\n".utf8).write(to: repo.appendingPathComponent("src/a.swift"))
    try git(repo, ["add", "."])
    try git(repo, ["commit", "-q", "-m", "first"])
    try git(repo, ["remote", "add", "origin", origin.path])
    try git(repo, ["push", "-q", "-u", "origin", "main"])

    let claude = scratch.appendingPathComponent("claude")
    let replay = repoRoot.appendingPathComponent("tests/claude-stream/replay_agent.py").path
    try Data("#!/bin/sh\nexec python3 '\(replay)' --fixture text \"$@\"\n".utf8).write(to: claude)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: claude.path)
    try JSONSerialization.data(withJSONObject: ["claude_path": claude.path]).write(to: root.appendingPathComponent("state/settings.json"))
    setenv("SHELL", "/bin/sh", 1)

    let suite = "bastion.test.a35.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    let config = AppConfig(enginePath: engine, toolPath: tool, hostsFile: root.appendingPathComponent("hosts.json"), localRoot: root)
    // A second host, on an address where nothing listens: for its chip menu and its forwards.
    let remote = HostRecord(
        id: "remote-1", name: "Work Mac", shortName: "Work", colorHex: "#f59e0b",
        endpoint: .webSocket(url: try #require(URL(string: "ws://127.0.0.1:9/v1/socket"))), deviceID: "device-9")
    try HostRecordFile(url: config.hostsFile).save([remote])
    let tokens = MemoryTokens()
    try tokens.setToken("token-9", forHost: remote.id)
    // Card A920: the window is the dock; its views are in its title bar and dock.
    let dock = dockHost()
    let app = AppModel(config: config, tokens: tokens, defaults: defaults, dock: dock)
    let content = dock.rootView
    // The owner does not look: the window is not key and the app is not active.
    app.chat.windowIsKey = { false }
    app.appIsActive = { false }
    let poster = FakePoster()
    app.notifier = Notifier(bundleIdentifier: "com.marclamy.bastion.test", makePoster: { poster })
    var opened: [URL] = []
    app.review.openURL = { opened.append($0) }
    // No alert in a test: a close of unsaved text would wait for a click.
    app.review.confirmDiscard = { _ in true }
    var vnc: [URL] = []
    app.openScreenSharing = { vnc.append($0) }
    // Card A963: a click on a notification brings the app forward through its opener; here it only records.
    var brought: [NSWindow?] = []
    app.bringAppForward = { brought.append($0) }

    do {
        try await app.start()
        try await eventually("the host sent its organizations") { !app.work.sections.isEmpty }
        let hostID = try #require(app.host.model.hosts.first?.id)
        let projectID = try await app.work.openProject(atPath: repo.path, onHost: hostID)
        let workspaceID = try #require(await app.work.newWorkspace(projectID: projectID, onHost: hostID))
        try await eventually("the workspace is ready") { app.work.selected?.workspace.state == .ready }
        let folder = root.appendingPathComponent("w/\(workspaceID)")
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("notes.txt").path))

        // The `git:` stream of the workspace on the screen: its branch, nothing behind.
        try await eventually("the state of the git: stream") { app.review.git != nil }
        #expect(app.review.git?.branch == app.work.selected?.workspace.branch && app.review.git?.behind == 0)
        #expect(app.review.key == ReviewController.Key(hostID: hostID, workspaceID: workspaceID))
        // No change yet: the header has no counts.
        try await eventually("the first diff") { app.review.diff != nil }
        content.layoutSubtreeIfNeeded()
        #expect(app.review.diff?.files.isEmpty == true && find(content, ReviewID.part("counts"))?.isHidden != false)

        // An agent changes a file: the Files drawer shows its state, the header its counts.
        try Data("one\ntwo\nthree\n".utf8).write(to: folder.appendingPathComponent("notes.txt"))
        dock.bringTabForward("files")
        try await eventually("the list of the files") { app.review.listing?.items.contains { $0.path == "notes.txt" && $0.state == .modified } == true }
        #expect(app.review.listing?.items.contains { $0.path == "src/a.swift" && $0.state == .clean } == true)
        try await eventually("the counts of the header") { text(reviewHeader(content), ChangesID.added) == "+1" }
        content.layoutSubtreeIfNeeded()
        #expect(find(content, FilesID.row("notes.txt")) != nil)

        // The file in the editor (design 15 showed it in the peek first); a save writes the disk of the host.
        app.review.send(FilesDrawerAction.open("notes.txt"))
        try await eventually("the editor shows the file") { (find(content, ReviewID.editor) as? EditorView)?.text == "one\ntwo\nthree\n" }
        let editor = try #require(find(content, ReviewID.editor) as? EditorView)
        try a35Type(editor, "one\ntwo\nthree\nfour\n")
        #expect(press(content, EditorID.save))
        try await eventually("the save is on the disk") {
            (try? String(contentsOf: folder.appendingPathComponent("notes.txt"), encoding: .utf8)) == "one\ntwo\nthree\nfour\n"
        }
        try await eventually("the editor has the new revision") { !editor.model.isSaving && editor.model.error.isEmpty && editor.model.conflict == nil }
        // The save reads the diff again: two lines more than the base.
        try await eventually("the counts after the save") { text(reviewHeader(content), ChangesID.added) == "+2" }

        // The file changes under the editor: a save with the old revision is a conflict, and nothing is written.
        try Data("theirs\n".utf8).write(to: folder.appendingPathComponent("notes.txt"))
        try a35Type(editor, "mine\n")
        #expect(press(content, EditorID.save))
        try await eventually("the conflict shows both texts") { editor.model.conflict?.theirs == "theirs\n" }
        #expect((try? String(contentsOf: folder.appendingPathComponent("notes.txt"), encoding: .utf8)) == "theirs\n")
        #expect(press(content, EditorID.keepMine))
        try await eventually("mine is on the disk") { (try? String(contentsOf: folder.appendingPathComponent("notes.txt"), encoding: .utf8)) == "mine\n" }
        try await eventually("the editor is clean again") { !app.review.editorIsDirty && editor.model.conflict == nil }
        #expect(press(content, EditorID.close) && find(content, ReviewID.editor) == nil)

        // The Changes drawer: the file and its diff, from the real `git diff`.
        dock.bringTabForward("changes")
        try await eventually("the diff of the file") {
            content.layoutSubtreeIfNeeded()
            return shownText(dock.panelView("changes")).contains("mine")
        }
        #expect(find(content, ChangesID.file("notes.txt")) != nil && dock.dockView.panel("changes")?.aside == "1", "1 file")
        content.layoutSubtreeIfNeeded()
        try shoot(content, size: Theme.Metric.referenceSize, as: "a35-engine-changes.png")

        // The Checks drawer of a branch with no GitHub origin: no pull request, and it says so.
        dock.bringTabForward("checks")
        // Card A921: the web's `Quiet` says the first sentence as its title and the rest under it.
        let hint = [text(content, ReviewID.hintText), text(content, DrawerHintView.detailID)].compactMap { $0 }.joined(separator: " ")
        #expect(hint.lowercased().contains("the origin of this project is not there"), "\(hint)")
        #expect(text(content, ReviewID.hintButton) == "Show changes" && isOn(content, ReviewID.hintButton))
        #expect(find(content, PullRequestBarID.action)?.isHidden != false, "no action button (Create PR) without a GitHub origin")

        // The host chip of the Local engine has no Screen Sharing: this Mac is the screen.
        #expect(app.hostChipMenu() == nil && app.hostChipMenu(forHost: hostID) == nil)
        // A host on the tailnet has it: a pick opens `vnc://<its address>`.
        let menu = try #require(app.hostChipMenu(forHost: remote.id))
        #expect(menu.items.map(\.title) == ["Screen Sharing"] && menu.items[0].identifier?.rawValue == HostChipMenuID.screenSharing)
        menu.performActionForItem(at: 0)
        #expect(vnc == [URL(string: "vnc://127.0.0.1")])
        // A forward to that host carries this device and its token; the Local engine needs none.
        #expect(
            app.review.forwardTarget(remote.id, workspaceID, 3000)
                == ForwardTarget(socketURL: try #require(URL(string: "ws://127.0.0.1:9/v1/socket")), deviceID: "device-9", token: "token-9", workspaceID: workspaceID, port: 3000))
        #expect(app.review.forwardTarget(hostID, workspaceID, 3000) == nil)

        // A turn ends while the owner does not look: one notification, and the count of the rail.
        #expect(poster.posted.isEmpty && !app.hasNextUnread && dock.unreadCount == 0)
        let chatID = try #require(await app.chat.newChat(inWorkspace: workspaceID, onHost: hostID))
        try await eventually("the chat shows") { app.chat.shown?.chatID == chatID && app.chat.model?.state.chat.chatID == chatID }
        #expect(await app.chat.sendPrompt("Say that you are ready", inWorkspace: workspaceID, onHost: hostID))
        try await eventually("the notification of the end of the turn") { poster.posted.contains { $0.notification.kind == .finished } }
        let note = try #require(poster.posted.first { $0.notification.kind == .finished })
        #expect(note.id == "chat.\(chatID)" && note.notification.chatID == chatID && note.notification.workspaceID == workspaceID)
        #expect(note.notification.title.hasSuffix("finished") && poster.asked == 1)
        try await eventually("the count of the rail") { dock.unreadCount == 1 }
        #expect(dock.dockView.panel(DockWorkShell.panelID)?.aside == "1", "the count after the title of the tab Workspaces")
        #expect(!app.hasNextUnread, "the chat on the screen is never the next one")

        // The owner looks at another place; a click on the notification shows the chat again.
        app.work.railClick(workspaceID)
        #expect(app.work.selected == nil && app.chat.shown == nil)
        try await eventually("the chat that is not on the screen is the next unread one") { app.hasNextUnread }
        // The click brings the app's window in front: through `AppModel.bringAppForward`, which the test records (card A963).
        let window = try #require(dock.window)
        poster.onOpen?(chatID, workspaceID)
        #expect(brought.count == 1 && brought.first.flatMap { $0 } === window, "the app's window was brought in front")
        #expect(!window.isVisible, "the test's window stays off the screen")
        #expect(app.work.selected?.workspace.workspaceID == workspaceID && app.chat.shown?.chatID == chatID)
        // "Next Unread" does the same from nowhere.
        app.work.railClick(workspaceID)
        #expect(app.chat.shown == nil)
        app.showNextUnread()
        #expect(app.chat.shown?.chatID == chatID)
        #expect(opened.isEmpty && vnc.count == 1)

        // Round 3. The archive: a file that git does not track and is too
        // small to matter is kept by the checkpoint; the worktree goes.
        try Data("kept by the checkpoint\n".utf8).write(to: folder.appendingPathComponent("draft.txt"))
        #expect(app.archive.blocked == nil)
        app.archive.open()
        try await eventually("the preview of the archive") { app.archive.sheet?.plan != nil || app.archive.sheet?.error.isEmpty == false }
        #expect(app.archive.sheet?.plan != nil, "\(app.archive.sheet?.error ?? "no sheet")")
        content.layoutSubtreeIfNeeded()
        #expect(app.archive.sheet?.error == "" && text(content, ArchiveSheetID.heading)?.hasPrefix("Archive ") == true)
        #expect(press(content, ArchiveSheetID.archive))
        try await eventually("the workspace is archived") {
            !app.archive.hasSheet && app.archive.rows(ofHost: hostID).contains { $0.id == workspaceID && $0.state == .archived }
        }
        #expect(!FileManager.default.fileExists(atPath: folder.path), "the worktree is gone")
        #expect(app.work.selected == nil && !app.work.sections.flatMap(\.projects).flatMap(\.rows).contains { $0.id == workspaceID })
        // The group "Archived" of the list has it (the end of the dock's list, in its look); "Restore" brings the work back.
        try inDockLook {
            let panel = try #require(dock.workShell.view.list as? WorkPanelView)
            panel.applyColors()
            content.layoutSubtreeIfNeeded()
            #expect(press(panel.list, ArchivedListID.head))
            content.layoutSubtreeIfNeeded()
            #expect(press(panel.list, ArchivedListID.restore(workspaceID)))
        }
        try await eventually("the workspace is back") { app.work.selected?.workspace.state == .ready && app.archive.rows(ofHost: hostID).isEmpty }
        #expect((try? String(contentsOf: folder.appendingPathComponent("draft.txt"), encoding: .utf8)) == "kept by the checkpoint\n")
        #expect((try? String(contentsOf: folder.appendingPathComponent("notes.txt"), encoding: .utf8)) == "mine\n", "the uncommitted change is back")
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
