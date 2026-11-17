import AppKit
import Foundation
import PitwallKit
import Testing

@testable import PitwallMacUI

// Tests of card A919: the dock window is the app's default (design 15 stays
// behind `--focus`), a chat is renamed from its tab, the archived workspaces
// are the last group of the Workspaces tab, and the title bar names the
// project and the port. The fixture's window (`A905Scene`) is never on the
// screen; the tests on a real engine start one in a temp folder, as `a917_`
// does, and need `cargo build -p pitwall-cli` in `engine/`.
//
// The dock window sets `Theme.style`, a global that other tests of this
// package read on the main actor while a test here waits. So a test that
// waits puts design 15's colors back once its window is made, and takes the
// theme again only for a check with no wait in it (`inTheme`), as `a917_`.

private let a919Shots = URL(fileURLWithPath: "/tmp/a919-shots")
private let tieRule = "chat:chat-tie-rule"
private let reviewChat = "chat:chat-review"

/// Picks an item of a menu as a click does: the action of its target.
@MainActor
private func pick(_ item: NSMenuItem) throws {
    let target = try #require(item.target)
    let action = try #require(item.action)
    #expect(item.isEnabled)
    _ = target.perform(action, with: item)
}

/// Waits until `condition` holds. Fails after 90 seconds, with `what`.
@MainActor
private func a919Eventually(_ what: String, _ condition: @MainActor () async -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(90)
    while !(await condition()) {
        guard ContinuousClock.now < deadline else {
            Issue.record("not in 90 seconds: \(what)")
            throw CancellationError()
        }
        try await Task.sleep(for: .milliseconds(20))
    }
}

/// The brightest pixel of `png` in `rect` (points from the top left of the
/// view that was drawn, at the scale 2 of `Snapshotter`). It reads the bytes
/// in the color space of the picture, as `Snapshotter.color` does.
private func brightest(in png: Data, _ rect: CGRect) -> NSColor? {
    guard let bitmap = NSBitmapImageRep(data: png) else { return nil }
    let top = CGFloat((1 << bitmap.bitsPerSample) - 1)
    var raw = [Int](repeating: 0, count: bitmap.samplesPerPixel)
    var best: (light: Int, parts: [CGFloat])?
    for y in max(0, Int(rect.minY * 2))..<min(bitmap.pixelsHigh, Int(rect.maxY * 2)) {
        for x in max(0, Int(rect.minX * 2))..<min(bitmap.pixelsWide, Int(rect.maxX * 2)) {
            bitmap.getPixel(&raw, atX: x, y: y)
            // The picture is opaque: the first three samples are the color, in either order of alpha.
            let color = bitmap.bitmapFormat.contains(.alphaFirst) ? Array(raw[1...3]) : Array(raw[0...2])
            let light = color.reduce(0, +)
            if light > best?.light ?? -1 { best = (light, color.map { CGFloat($0) / top } + [1]) }
        }
    }
    guard var parts = best?.parts else { return nil }
    return NSColor(colorSpace: bitmap.colorSpace, components: &parts, count: parts.count).usingColorSpace(.sRGB)
}

// MARK: - The window of the program

@Test func a919_theProgramOpensTheDockWindowAndDesign15sOnlyWithFocus() {
    #expect(AppWindow(arguments: ["PitwallApp"]) == .dock)
    #expect(AppWindow(arguments: ["PitwallApp", "--fixture"]) == .dock)
    #expect(AppWindow(arguments: ["PitwallApp", "--fixture", "--screenshot", "out.png"]) == .dock)
    #expect(AppWindow(arguments: ["PitwallApp", "--root", "/tmp/try", "--window-dump", "--background"]) == .dock)
    // The flag of card A911 is still accepted, and changes nothing.
    #expect(AppWindow(arguments: ["PitwallApp", "--dock"]) == .dock)
    #expect(AppWindow(arguments: ["PitwallApp", "--fixture", "--dock"]) == .dock)
    #expect(AppWindow(arguments: ["PitwallApp", "--focus"]) == .focus)
    #expect(AppWindow(arguments: ["PitwallApp", "--fixture", "--focus", "--drawer", "terminal"]) == .focus)
    #expect(AppWindow(arguments: ["PitwallApp", "--dock", "--focus"]) == .focus)
}

// MARK: - Renaming a chat from its tab (fixture)

private struct A919Dialer: TransportDialer {
    let host: A35Host

    func dial() async throws -> any Transport {
        A919Transport(host: host, link: await host.accept())
    }
}

private struct A919Transport: Transport {
    let host: A35Host
    let link: Int

    func send(_ frame: Data) async throws { try await host.received(link, frame) }
    func receive() async throws -> Data? { await host.next(link) }
    func close() async { await host.cut(link) }
}

/// A host in memory that the test scripts (`A35Host`), and a connection
/// to it that is ready.
@MainActor
private final class A919Link {
    let host = A35Host()
    let connection: Connection
    private var reader: Task<Void, Never>?

    init(answer: @escaping @Sendable (PWCommand) -> PWCommandResult.OneOf_Result?) async throws {
        await host.set(answer: answer)
        connection = Connection(
            dialer: A919Dialer(host: host), credentials: Credentials(deviceID: "device", token: "token", build: "test"),
            timing: ConnectionTiming(pingInterval: 30, handshakeTimeout: 5, probeTimeout: 0.2, reconnectDelays: [0]))
        var ready = false
        let connection = connection
        reader = Task { @MainActor in
            for await event in connection.events {
                if case .state(.ready) = event { ready = true }
            }
        }
        await connection.start()
        try await a919Eventually("the connection is ready") { ready }
    }

    /// The new titles that the host got: the chat and the title of each.
    func updates() async -> [[String]] {
        await host.commands.compactMap { command in
            if case .updateChat(let update)? = command.body { return [update.chatID, update.title] }
            return nil
        }
    }

    func stop() async {
        await connection.stop()
        reader?.cancel()
    }
}

@MainActor @Test func a919_renameInTheMenuOfAChatTabEditsItsTitleInPlaceReturnSendsItAndEscapeKeepsTheOldOne() async throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let link = try await A919Link { command in
        guard case .updateChat(let update)? = command.body else { return nil }
        var chat = PWChat()
        chat.chatID = update.chatID
        chat.title = update.title
        return .chat(chat)
    }
    let chat = try #require(scene.controller.chat)
    chat.connection = { _ in link.connection }
    // The dock's colors stay out of the other tests while this one waits.
    Theme.style = nil
    do {
        let group = try #require(scene.dock.groupView(try scene.groupID(holding: reviewChat)))
        // Only a chat's tab has a menu, and it says "Rename…".
        let menu = try #require(group.tabMenu(for: reviewChat))
        #expect(menu.items.map(\.title) == ["Rename…"] && menu.items[0].identifier == DockTabMenuID.rename)
        for panel in ["workspaces", "changes", "term:t-tests"] {
            #expect(scene.dock.groupView(try scene.groupID(holding: panel))?.tabMenu(for: panel) == nil, "\(panel) has no menu")
        }
        // A right click on the tab opens it; on the "+" there is none.
        func rightClick(at point: CGPoint) throws -> NSEvent {
            try #require(
                NSEvent.mouseEvent(
                    with: .rightMouseDown, location: scene.dock.convert(point, to: nil), modifierFlags: [], timestamp: 0,
                    windowNumber: scene.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }
        #expect(group.menu(for: try rightClick(at: scene.tab(reviewChat)))?.items.first?.identifier == DockTabMenuID.rename)
        let plus = group.convert(group.plusRect, to: scene.dock)
        #expect(group.menu(for: try rightClick(at: CGPoint(x: plus.midX, y: plus.midY))) == nil)

        // "Rename…": a field over the tab, with the chat's title, which has the keyboard.
        try pick(menu.items[0])
        let field = try #require(scene.dock.renameField)
        #expect(scene.dock.renaming == reviewChat && field.superview === group && find(scene.root, DockRenameField.id) === field)
        #expect(field.field.stringValue == "Review before merge" && field.field.currentEditor() != nil)
        let index = try #require(group.group.tabs.firstIndex(of: reviewChat))
        let tab = group.tabRects[index]
        #expect(field.frame.minX == tab.minX && field.frame.minY == tab.minY && field.frame.height == tab.height)
        #expect(field.frame.width >= max(tab.width, DockMetrics.renameMinWidth), "room for a longer title")
        // A picture with no wait: the theme for this moment only.
        Theme.style = scene.style.tokens
        try FileManager.default.createDirectory(at: a919Shots, withIntermediateDirectories: true)
        try scene.png().write(to: a919Shots.appendingPathComponent("a919-rename-field-graphite.png"))
        Theme.style = nil

        // Return: the field goes, and the controller sends the new title to the host.
        #expect(type(scene.root, DockRenameField.id + ".text", "Review, second pass"))
        #expect(scene.dock.renameField == nil && scene.dock.renaming == nil && find(scene.root, DockRenameField.id) == nil)
        try await a919Eventually("the host got the new title") { await link.updates() == [[Fixture.chatIDs[1], "Review, second pass"]] }

        // Escape: the old title stays, and nothing is sent.
        try pick(try #require(scene.dock.groupView(try scene.groupID(holding: tieRule))?.tabMenu(for: tieRule)).items[0])
        let again = try #require(scene.dock.renameField)
        #expect(again.field.stringValue == "Tie-break rule")
        again.field.stringValue = "Not this"
        #expect(again.control(again.field, textView: NSTextView(), doCommandBy: #selector(NSResponder.cancelOperation(_:))))
        #expect(scene.dock.renameField == nil && scene.dock.panel(tieRule)?.title == "Tie-break rule")

        // A title left as it was, and a tab that closes under its field: nothing is sent.
        try pick(try #require(group.tabMenu(for: reviewChat)).items[0])
        #expect(type(scene.root, DockRenameField.id + ".text", "Review before merge"))
        try pick(try #require(group.tabMenu(for: reviewChat)).items[0])
        #expect(scene.dock.renameField != nil)
        scene.dock.change { $0.close(reviewChat) }
        #expect(scene.dock.renameField == nil)
        try await Task.sleep(for: .milliseconds(200))
        #expect(await link.updates().count == 1)
    } catch {
        await link.stop()
        throw error
    }
    await link.stop()
}

// MARK: - The archived workspaces (fixture)

/// The tab Workspaces of the fixture's dock, with the days of the archived
/// rows pinned as design 15's sample pins them.
@MainActor
private struct ArchivedTab {
    let scene: A905Scene
    let shell: DockWorkShell
    let archive: ArchiveController
    let panel: WorkPanelView
    var list: WorkspaceListView { panel.list }

    init() throws {
        scene = try A905Scene(theme: "graphite")
        shell = try #require(scene.controller.workShell)
        archive = try #require(shell.archive)
        archive.now = { Date(timeIntervalSince1970: 1_794_493_380) }
        archive.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        archive.locale = Locale(identifier: "en_US_POSIX")
        shell.render()
        panel = try #require(shell.view.list as? WorkPanelView)
        scene.root.layoutSubtreeIfNeeded()
    }

    /// The archived rows that show, from the top down.
    var rows: [String] {
        findAll(list, prefix: "archived.row.")
            .filter { !$0.isHiddenOrHasHiddenAncestor }
            .sorted { topFrame($0, in: list).minY < topFrame($1, in: list).minY }
            .compactMap { $0.identifier?.rawValue }
            .map { String($0.dropFirst("archived.row.".count)) }
    }

    func layout() {
        scene.root.layoutSubtreeIfNeeded()
    }

    /// The pointer comes over `view`.
    func hover(_ view: NSView) throws {
        let event = try #require(
            NSEvent.enterExitEvent(
                with: .mouseEntered, location: view.convert(CGPoint(x: 4, y: 4), to: nil), modifierFlags: [], timestamp: 0,
                windowNumber: scene.window.windowNumber, context: nil, eventNumber: 0, trackingNumber: 0, userData: nil))
        view.mouseEntered(with: event)
        layout()
    }
}

/// Every view of a type under `root`.
@MainActor
private func views<T: NSView>(_ root: NSView, of type: T.Type) -> [T] {
    ((root as? T).map { [$0] } ?? []) + root.subviews.flatMap { views($0, of: type) }
}

@MainActor @Test func a919_theArchivedGroupIsTheLastOfTheWorkspacesTabFoldedAndUnfoldedListsTheArchivedWorkspaces() throws {
    let tab = try ArchivedTab()
    defer { tab.scene.finish() }
    let list = tab.list

    // At the end of the list, under every group and "Add a project", folded.
    let heading = try #require(find(list, ArchivedListID.head) as? NSButton)
    #expect(heading.accessibilityLabel() == "Archived, 2")
    let top = topFrame(heading, in: list)
    #expect(top.height == Theme.List.headingHeight)
    let others = findAll(list, prefix: "work.").filter { !$0.isHiddenOrHasHiddenAncestor }
    #expect(others.count > 11 && others.allSatisfy { topFrame($0, in: list).maxY <= top.minY })
    #expect(topFrame(try #require(find(list, WorkID.addProject)), in: list).maxY + Theme.List.groupGap == top.minY)
    #expect(tab.rows.isEmpty, "folded at the start")
    // Design 15's group under the list stays empty in the dock: one group, in the list.
    #expect(views(tab.panel, of: ArchivedListView.self).allSatisfy { $0.rows.isEmpty })

    // A click on the heading unfolds it: the archived workspaces, the newest archive first.
    #expect(press(list, ArchivedListID.head))
    tab.layout()
    #expect(tab.rows == ["ws-onboarding", "ws-push-tokens"])
    #expect(tab.rows == tab.archive.rows(ofHost: Fixture.workHostID).map(\.id))
    #expect(text(list, ArchivedListID.name("ws-onboarding")) == "Onboarding copy" && text(list, ArchivedListID.meta("ws-onboarding")) == "9 Nov")
    #expect(text(list, ArchivedListID.name("ws-push-tokens")) == "Push token cleanup" && text(list, ArchivedListID.meta("ws-push-tokens")) == "3 Oct")
    // In A914's look: a row of 32 with the corners of a row, the name in `soft` where the names of the workspaces start.
    let row = try #require(find(list, ArchivedListID.row("ws-onboarding")))
    let frame = topFrame(row, in: list)
    #expect(frame.minY > topFrame(heading, in: list).maxY && frame.height == Theme.List.rowHeight)
    #expect(row.layer?.cornerRadius == Theme.List.rowRadius)
    let name = try #require(find(list, ArchivedListID.name("ws-onboarding")) as? NSTextField)
    #expect(name.textColor == Theme.Color.soft && name.font?.pointSize == Theme.List.nameSize)
    let workspaceName = try #require(find(list, WorkID.rowName(Fixture.chatWorkspaceID)))
    #expect(topFrame(name, in: list).minX == topFrame(workspaceName, in: list).minX)
    let day = try #require(find(list, ArchivedListID.meta("ws-onboarding")))
    #expect(abs(topFrame(day, in: list).maxX - (frame.maxX - Theme.List.rowPaddingX)) <= 1, "the day at the right")
    // "Restore" and "Delete" show under the pointer, in place of the day.
    let restore = try #require(find(list, ArchivedListID.restore("ws-onboarding")))
    let delete = try #require(find(list, ArchivedListID.delete("ws-onboarding")))
    #expect(restore.alphaValue == 0 && delete.alphaValue == 0)
    try tab.hover(row)
    #expect(restore.alphaValue == 1 && delete.alphaValue == 1 && day.isHidden)
    #expect(topFrame(restore, in: list).maxX < topFrame(delete, in: list).minX && abs(topFrame(delete, in: list).maxX - (frame.maxX - Theme.List.rowPaddingX)) <= 1)
    try FileManager.default.createDirectory(at: a919Shots, withIntermediateDirectories: true)
    try tab.scene.png().write(to: a919Shots.appendingPathComponent("a919-archived-open-graphite.png"))

    // The heading folds it again.
    #expect(press(list, ArchivedListID.head))
    tab.layout()
    #expect(tab.rows.isEmpty)

    // In a lower window the list scrolls: the rows of the group come into view as it opens.
    tab.scene.window.setContentSize(NSSize(width: Theme.Metric.referenceSize.width, height: 700))
    tab.layout()
    let lastRow = { find(list, ArchivedListID.row("ws-push-tokens")) }
    #expect(press(list, ArchivedListID.head))
    tab.layout()
    let last = try #require(lastRow())
    #expect(last.visibleRect.height == last.bounds.height && last.bounds.height > 0, "the last row shows")
}

@MainActor @Test func a919_restoreAndDeleteInTheArchivedGroupDoWhatDesign15sDo() throws {
    // Design 15's sample: its group under the list, with no host.
    let design15 = try Fixture.chatWindow(panel: .list)
    _ = host(design15.shell, size: Theme.Metric.referenceSize)
    #expect(press(design15.shell, ArchivedListID.restore("ws-onboarding")))
    let restored = design15.archive.rows(ofHost: Fixture.workHostID)
    #expect(restored.first?.state == .failed("No connection to this host"))
    #expect(press(design15.shell, ArchivedListID.delete("ws-push-tokens")))
    let asked = try #require(design15.archive.deleteSheet)

    let tab = try ArchivedTab()
    defer { tab.scene.finish() }
    let list = tab.list
    #expect(press(list, ArchivedListID.head))
    tab.layout()
    // "Restore": the same call, the same row after it; the failure is a line under the name, in `del`.
    #expect(press(list, ArchivedListID.restore("ws-onboarding")))
    tab.layout()
    #expect(tab.archive.rows(ofHost: Fixture.workHostID) == restored)
    let failure = try #require(find(list, ArchivedListID.meta("ws-onboarding")) as? NSTextField)
    #expect(failure.stringValue == "No connection to this host" && failure.textColor == Theme.Color.del && failure.toolTip == "No connection to this host")
    let row = topFrame(try #require(find(list, ArchivedListID.row("ws-onboarding"))), in: list)
    let name = topFrame(try #require(find(list, ArchivedListID.name("ws-onboarding"))), in: list)
    #expect(row.height == Theme.List.detailRowHeight && topFrame(failure, in: list).minY > name.maxY)
    #expect(isOn(list, ArchivedListID.restore("ws-onboarding")) && isOn(list, ArchivedListID.delete("ws-onboarding")), "both buttons stay")

    // "Delete": the sheet that asks for the name, over the whole dock window.
    #expect(press(list, ArchivedListID.delete("ws-push-tokens")))
    tab.layout()
    #expect(tab.archive.deleteSheet == asked)
    #expect(text(tab.scene.root, DeleteWorkspaceID.heading) == "Delete Push token cleanup?")
    let overlay = try #require(tab.scene.root.subviews.last)
    #expect(find(overlay, DeleteWorkspaceID.heading) != nil && overlay.frame == tab.scene.root.bounds)
    // The work draws again: the sheet of the archive stays.
    tab.shell.render()
    #expect(find(tab.scene.root, DeleteWorkspaceID.heading) != nil)
    // The name typed and "Delete": with no host, the sheet says so, as design 15's.
    #expect(!isOn(tab.scene.root, DeleteWorkspaceID.delete))
    #expect(type(tab.scene.root, DeleteWorkspaceID.name, "Push token cleanup"))
    #expect(press(tab.scene.root, DeleteWorkspaceID.delete))
    #expect(tab.archive.deleteSheet?.error == "No connection to this host.")
    #expect(press(tab.scene.root, DeleteWorkspaceID.cancel))
    #expect(!tab.archive.hasSheet && find(tab.scene.root, DeleteWorkspaceID.heading) == nil)
}

// MARK: - The title bar (fixture)

@MainActor @Test func a919_theTitleBarShowsTheProjectAndThePortOfTheWorkspaceAfterItsBranch() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let root = scene.controller.root
    // The sample workspace: in the project fitfight, its ports from 41010.
    #expect(root.title == "Standings tie-break" && root.branch == "bern/standings-tie-break")
    #expect(root.detail == "fitfight :41010")
    let rect = try #require(root.detailRect)
    let png = try scene.png()
    try FileManager.default.createDirectory(at: a919Shots, withIntermediateDirectories: true)
    try png.write(to: a919Shots.appendingPathComponent("a919-title-bar-graphite.png"))
    // In `mute`, after the branch with the title bar's space, and nothing in that space.
    #expect(close(brightest(in: png, rect), Theme.List.mute, tolerance: 10), "\(String(describing: brightest(in: png, rect)))")
    let tokens = StyleTokens.of("graphite")
    let gap = CGRect(x: rect.minX - DockMetrics.titleSpacing + 1, y: rect.minY, width: DockMetrics.titleSpacing - 2, height: rect.height)
    #expect(close(brightest(in: png, gap), tokens.window.color(), tolerance: 3), "nothing between the branch and the project")
    let branchSize = NSAttributedString(string: root.branch, attributes: [.font: tokens.font(DockMetrics.branchFont)]).size()
    let branchStrip = CGRect(x: rect.minX - DockMetrics.titleSpacing - ceil(branchSize.width), y: rect.minY, width: ceil(branchSize.width), height: rect.height)
    #expect(close(brightest(in: png, branchStrip), tokens.soft.color(), tolerance: 10), "the branch just before it, in `soft`")

    // Another workspace, of another project.
    let panel = try #require(scene.controller.workShell?.view.list as? WorkPanelView)
    #expect(press(panel, WorkID.row("ws-admin")))
    #expect(root.title == "Admin charts" && root.detail == "ide :41070")

    // The parts alone, and nothing when the workspace has neither.
    var workspace = PWWorkspace()
    workspace.workspaceID = "w"
    #expect(DockRootView.detail(of: nil) == "")
    #expect(DockRootView.detail(of: WorkSelection(hostID: "h", workspace: workspace, project: nil)) == "")
    var project = PWProject()
    project.name = "web"
    #expect(DockRootView.detail(of: WorkSelection(hostID: "h", workspace: workspace, project: project)) == "web")
    workspace.portBase = 3000
    #expect(DockRootView.detail(of: WorkSelection(hostID: "h", workspace: workspace, project: project)) == "web :3000")
    #expect(DockRootView.detail(of: WorkSelection(hostID: "h", workspace: workspace, project: nil)) == ":3000")
    root.show(title: "Admin charts", branch: "bern/admin-charts", detail: "")
    #expect(root.detailRect == nil)
}

// MARK: - On a real engine (as `a917_`)

private final class A919Tokens: TokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var tokens: [String: String] = [:]

    func token(forHost hostID: String) throws -> String? { lock.withLock { tokens[hostID] } }
    func setToken(_ token: String?, forHost hostID: String) throws { lock.withLock { tokens[hostID] = token } }
}

private func a919Run(_ program: String, _ arguments: [String], in folder: URL) throws {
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

/// An app on its own Local engine in /tmp, in the window that `arguments`
/// ask for, made by `AppWindow` as `main.swift` makes it; the agent `codex`
/// is the replay agent of `tests/codex-stream/` (as in `a913_`).
@MainActor
private final class A919Rig {
    let scratch = URL(fileURLWithPath: "/private/tmp/pw-a919-\(UUID().uuidString.prefix(8).lowercased())")
    let suite = "pitwall.test.a919.\(UUID().uuidString)"
    let app: AppModel
    let controller: NSWindowController
    let style: StyleModel
    var repo: URL { scratch.appendingPathComponent("repo") }

    init(arguments: [String]) throws {
        let bin = repoRoot.appendingPathComponent("engine/target/debug")
        let engine = bin.appendingPathComponent("pitwalld")
        let tool = bin.appendingPathComponent("pitwall")
        try #require(FileManager.default.isExecutableFile(atPath: engine.path), "\(engine.path) is missing. Run `cargo build` in engine/ first")
        try #require(FileManager.default.isExecutableFile(atPath: tool.path), "\(tool.path) is missing. Run `cargo build` in engine/ first")
        // A short root: the path of a Unix socket is at most 103 bytes.
        let root = scratch.appendingPathComponent("e")
        for folder in [scratch.appendingPathComponent("repo"), root.appendingPathComponent("state")] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        let repo = scratch.appendingPathComponent("repo")
        try Data("# repo\n".utf8).write(to: repo.appendingPathComponent("README.md"))
        try a919Run("/usr/bin/git", ["init", "-q", "-b", "main"], in: repo)
        try a919Run("/usr/bin/git", ["add", "."], in: repo)
        try a919Run(
            "/usr/bin/git", ["-c", "user.name=Test", "-c", "user.email=test@example.com", "-c", "commit.gpgsign=false", "commit", "-q", "-m", "one"],
            in: repo)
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
        try JSONSerialization.data(withJSONObject: ["agent_paths": ["codex": program.path]]).write(to: root.appendingPathComponent("state/settings.json"))
        // The terminals run a plain shell, not the login shell of the person.
        setenv("SHELL", "/bin/sh", 1)
        let defaults = try #require(UserDefaults(suiteName: suite))
        style = StyleModel(defaults: try #require(UserDefaults(suiteName: suite + ".style")))
        let config = AppConfig(enginePath: engine, toolPath: tool, hostsFile: root.appendingPathComponent("hosts.json"), localRoot: root)
        // As `main.swift`: the layouts in dock/ beside the host file.
        (app, controller) = AppWindow(arguments: arguments).open(style: style, layouts: root.appendingPathComponent("dock")) { dock in
            AppModel(config: config, tokens: A919Tokens(), defaults: defaults, dock: dock)
        }
        Theme.style = nil
        app.chat.windowIsKey = { true }
        app.appIsActive = { true }
    }

    var hostID: String { app.host.model.hosts.first?.id ?? "" }
    var dock: DockWindowController? { controller as? DockWindowController }

    func layout() {
        controller.window?.contentView?.layoutSubtreeIfNeeded()
    }

    /// `body` with the dock's theme in `Theme.style`, as the app has it all
    /// the time. It must not wait.
    func inTheme<T>(_ body: () throws -> T) rethrows -> T {
        Theme.style = style.tokens
        defer { Theme.style = nil }
        return try body()
    }

    /// Runs `body` on the started app, and stops the app and removes its folder after it, also when it fails.
    func run(_ body: () async throws -> Void) async throws {
        do {
            try await app.start()
            try await a919Eventually("the host sent its organizations") { !self.app.work.sections.isEmpty }
            try await body()
        } catch {
            await stop()
            throw error
        }
        await stop()
    }

    private func stop() async {
        await app.stop()
        for name in [suite, suite + ".style"] { UserDefaults.standard.removePersistentDomain(forName: name) }
        try? FileManager.default.removeItem(at: scratch)
    }

    /// A workspace of the repository, ready and selected.
    func newWorkspace() async throws -> PWWorkspace {
        let projectID = try await app.work.openProject(atPath: repo.path, onHost: hostID)
        let workspaceID = try #require(await app.work.newWorkspace(projectID: projectID, onHost: hostID))
        try await a919Eventually("the new workspace is ready and selected") {
            self.app.work.selected?.workspace.workspaceID == workspaceID && self.app.work.selected?.workspace.state == .ready
        }
        layout()
        return try #require(app.work.selected?.workspace)
    }
}

@MainActor @Test func a919_onARealEngineTheAppsDefaultWindowIsTheDockAndFocusGivesDesign15s() async throws {
    // No flag: the dock window, with the app's work in it.
    let rig = try A919Rig(arguments: ["PitwallApp"])
    try await rig.run {
        let dock = try #require(rig.dock)
        let host = try #require(rig.app.host as? DockAppHost)
        #expect(host.controller === dock && dock.window?.contentView === dock.root)
        #expect(rig.app.shell.window == nil, "design 15's shell is in no window")
        let workspace = try await rig.newWorkspace()
        rig.layout()
        #expect(dock.root.title == workspace.name && dock.root.branch == workspace.branch)
        #expect(rig.app.work.selected?.project?.name == "repo" && workspace.portBase != 0)
        #expect(dock.root.detail == "repo :\(workspace.portBase)")
        let panel = try #require(dock.workShell?.view.list as? WorkPanelView)
        #expect(find(panel.list, WorkID.row(workspace.workspaceID)) != nil, "the Workspaces tab lists it")
    }

    // `--focus`: design 15's window, as before this card.
    let focus = try A919Rig(arguments: ["PitwallApp", "--focus"])
    try await focus.run {
        let window = try #require(focus.controller as? FocusWindowController)
        #expect(window.window?.contentView === focus.app.shell)
        #expect((focus.app.host as? FocusShellView) === focus.app.shell)
        let workspace = try await focus.newWorkspace()
        #expect(focus.app.shell.model.title == workspace.name)
    }
}

@MainActor @Test func a919_onARealEngineRenameInAChatTabRenamesTheChatInTheTabAndOnTheHost() async throws {
    let rig = try A919Rig(arguments: ["PitwallApp"])
    try await rig.run {
        let dock = try #require(rig.dock)
        let workspace = try await rig.newWorkspace()
        let chatID = try #require(await rig.app.chat.newChat(inWorkspace: workspace.workspaceID, onHost: rig.hostID, agent: "codex"))
        let panel = "chat:\(chatID)"
        try await a919Eventually("the chat's tab is in the dock") { dock.dock.model.group(holding: panel) != nil }
        rig.layout()
        @MainActor func title() -> String? {
            rig.app.chat.chats(ofWorkspace: workspace.workspaceID, onHost: rig.hostID).first { $0.chatID == chatID }?.title
        }
        let before = try #require(title())

        let groupID = try #require(dock.dock.model.group(holding: panel)).id
        let group = try #require(dock.dock.groupView(groupID))
        try pick(try #require(group.tabMenu(for: panel)).items[0])
        let field = try #require(dock.dock.renameField)
        #expect(field.field.stringValue == before)
        #expect(type(dock.root, DockRenameField.id + ".text", "Tie-break, take two"))
        #expect(dock.dock.renameField == nil)
        try await a919Eventually("the host renamed the chat, and its tab follows") {
            title() == "Tie-break, take two" && dock.dock.panel(panel)?.title == "Tie-break, take two"
        }

        // Escape keeps the name.
        try pick(try #require(group.tabMenu(for: panel)).items[0])
        let again = try #require(dock.dock.renameField)
        #expect(again.field.stringValue == "Tie-break, take two")
        again.field.stringValue = "Not this"
        #expect(again.control(again.field, textView: NSTextView(), doCommandBy: #selector(NSResponder.cancelOperation(_:))))
        try await Task.sleep(for: .milliseconds(300))
        #expect(title() == "Tie-break, take two" && dock.dock.panel(panel)?.title == "Tie-break, take two")
    }
}

@MainActor @Test func a919_onARealEngineAnArchivedWorkspaceIsInTheArchivedGroupOfTheListAndRestoreBringsItBack() async throws {
    let rig = try A919Rig(arguments: ["PitwallApp"])
    try await rig.run {
        let dock = try #require(rig.dock)
        let workspace = try await rig.newWorkspace()
        let panel = try #require(dock.workShell?.view.list as? WorkPanelView)
        rig.inTheme {
            panel.applyColors()
            rig.layout()
        }
        #expect(find(panel.list, ArchivedListID.head) == nil, "no archived workspace, no group")

        // The archive, from the menu item: its sheet covers the dock window.
        rig.app.archive.open()
        try await a919Eventually("the preview of the archive") { rig.app.archive.sheet?.plan != nil || rig.app.archive.sheet?.error.isEmpty == false }
        rig.layout()
        #expect(press(dock.root, ArchiveSheetID.archive))
        try await a919Eventually("the workspace is archived") {
            !rig.app.archive.hasSheet && rig.app.archive.rows(ofHost: rig.hostID).contains { $0.id == workspace.workspaceID && $0.state == .archived }
        }

        try rig.inTheme {
            // The list draws again in the dock's look, as the app has it.
            panel.applyColors()
            rig.layout()
            #expect(find(panel.list, WorkID.row(workspace.workspaceID)) == nil)
            let heading = try #require(find(panel.list, ArchivedListID.head) as? NSButton)
            #expect(heading.accessibilityLabel() == "Archived, 1")
            #expect(views(panel, of: ArchivedListView.self).allSatisfy { $0.rows.isEmpty }, "design 15's group stays empty in the dock")
            #expect(press(panel.list, ArchivedListID.head))
            rig.layout()
            #expect(text(panel.list, ArchivedListID.name(workspace.workspaceID)) == workspace.name)
            // "Restore": what design 15's does, on the engine.
            #expect(press(panel.list, ArchivedListID.restore(workspace.workspaceID)))
        }
        try await a919Eventually("the workspace is back and selected") {
            rig.app.work.selected?.workspace.workspaceID == workspace.workspaceID && rig.app.work.selected?.workspace.state == .ready
                && rig.app.archive.rows(ofHost: rig.hostID).isEmpty
        }
        rig.inTheme {
            panel.applyColors()
            rig.layout()
        }
        #expect(find(panel.list, ArchivedListID.head) == nil && find(panel.list, WorkID.row(workspace.workspaceID)) != nil)
    }
}
