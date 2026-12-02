import AppKit
import Foundation
import BastionKit
import Testing

@testable import BastionMacUI

// Card A926, the builder's tests: part 8's screens reached in the dock
// window. An `AppModel` on the dock (`dockHost()`), joined to three hosts in
// memory that the test scripts, as A806's tests do: the Local engine of
// this Mac, `build-box` and `lab-16`, each of protocol 2 with the feature
// `move`. The window is never shown, and nothing is sent to a real host.

private let a926Ready = "a926aaaa-0000-4000-8000-000000000001"
private let a926Moving = "a926aaaa-0000-4000-8000-000000000002"
private let a926Moved = "a926aaaa-0000-4000-8000-000000000003"
private let a926Chat = "a926cccc-0000-4000-8000-000000000001"

/// A host in memory: a welcome of protocol 2 with its host ID and `move`,
/// a snapshot with its workspaces and chats, `done` for every command (a
/// check of a move answers an empty preview and nothing lacking). It keeps
/// every command.
private actor A926Host {
    private struct Link {
        var queue: [Data?] = []
        var waiter: CheckedContinuation<Data?, Never>?
        var open = true
    }

    private var links: [Int: Link] = [:]
    private var newest = 0
    private let hostID: String
    private let snapshot: BNHostSnapshot
    private(set) var commands: [BNCommand] = []

    init(hostID: String, workspaces: [BNWorkspace], chats: [BNChat] = []) {
        self.hostID = hostID
        var project = BNProject()
        project.projectID = "p1"
        project.name = "fitfight"
        project.kind = .git
        var snapshot = BNHostSnapshot()
        snapshot.projects = [project]
        snapshot.workspaces = workspaces
        snapshot.chats = chats
        self.snapshot = snapshot
    }

    func accept() -> Int {
        newest += 1
        links[newest] = Link()
        return newest
    }

    func next(_ link: Int) async -> Data? {
        if links[link]?.queue.isEmpty == false { return links[link]?.queue.removeFirst() ?? nil }
        guard links[link]?.open == true else { return nil }
        return await withCheckedContinuation { links[link]?.waiter = $0 }
    }

    private func push(_ link: Int, _ frame: Data?) {
        if let waiter = links[link]?.waiter {
            links[link]?.waiter = nil
            waiter.resume(returning: frame)
        } else {
            links[link]?.queue.append(frame)
        }
    }

    func cut(_ link: Int) {
        guard links[link]?.open == true else { return }
        links[link]?.open = false
        push(link, nil)
    }

    func received(_ link: Int, _ frame: Data) throws {
        guard links[link]?.open == true else { throw TransportError.notConnected("cut") }
        guard case .message(let message)? = try? FrameCodec.decodeFromClient(frame) else { return }
        var reply = BNHostMessage()
        switch message.body {
        case .hello:
            reply.welcome.protocol = 2
            reply.welcome.hostID = hostID
            reply.welcome.features = ["terminals", "workspaces", "move"]
        case .ping(let ping):
            reply.pong.nonce = ping.nonce
        case .subscribe(let subscribe):
            guard subscribe.stream == "host" else { return }
            reply.resumeReset.handle = subscribe.handle
            reply.resumeReset.reason = .snapshotOnly
            reply.resumeReset.host.seq = 0
            reply.resumeReset.host.snapshot = snapshot
        case .command(let command):
            commands.append(command)
            reply.commandResult.commandID = command.commandID
            switch command.body {
            case .previewMove(let preview):
                var answer = BNMovePreview()
                answer.bytes = 10
                answer.head.workspaceID = preview.workspaceID
                reply.commandResult.result = .movePreview(answer)
            case .moveInBegin:
                reply.commandResult.result = .moveInStatus(BNMoveInStatus())
            default:
                reply.commandResult.result = .done(BNDone())
            }
        default:
            return
        }
        if let frame = try? FrameCodec.encode(reply) { push(link, frame) }
    }
}

private struct A926Dialer: TransportDialer {
    let host: A926Host
    func dial() async throws -> any Transport { A926Transport(host: host, link: await host.accept()) }
}

private struct A926Transport: Transport {
    let host: A926Host
    let link: Int
    func send(_ frame: Data) async throws { try await host.received(link, frame) }
    func receive() async throws -> Data? { await host.next(link) }
    func close() async { await host.cut(link) }
}

private struct A926Tokens: TokenStore {
    func token(forHost hostID: String) throws -> String? { "token" }
    func setToken(_ token: String?, forHost hostID: String) throws {}
}

@MainActor
private final class A926QuietPoster: NotificationPoster {
    var onOpen: (@MainActor (_ chatID: String, _ workspaceID: String) -> Void)?
    func requestPermission() {}
    func post(id: String, notification: ChatNotification) {}
}

private func a926Workspace(_ id: String, _ name: String, _ state: BNWorkspaceState, created: UInt64) -> BNWorkspace {
    var workspace = BNWorkspace()
    workspace.workspaceID = id
    workspace.projectID = "p1"
    workspace.name = name
    workspace.branch = "marc/\(name)"
    workspace.state = state
    workspace.createdMs = created
    return workspace
}

/// The app with This Mac, `build-box` and `lab-16`. On `build-box`: a
/// workspace ready to move that came from `lab-16`, one that moves to This
/// Mac, and one that moved there (This Mac holds it, ready), with a chat.
@MainActor
private final class A926Bench {
    let app: AppModel
    let dock: DockAppHost
    let local: A926Host
    let box: A926Host
    let lab: A926Host
    private let suite: String
    private let root: URL

    init() async throws {
        var ready = a926Workspace(a926Ready, "tie-break", .ready, created: 3)
        ready.cameFromHostID = "host-lab"
        var moving = a926Workspace(a926Moving, "standings", .moving, created: 2)
        moving.step = .moveOut
        moving.moveID = "move-a926"
        moving.movedToHostID = "host-local"
        var moved = a926Workspace(a926Moved, "invite-links", .moved, created: 1)
        moved.movedToHostID = "host-local"
        var chat = BNChat()
        chat.chatID = a926Chat
        chat.workspaceID = a926Moved
        chat.title = "Invite copy"
        chat.agent = "claude"
        local = A926Host(hostID: "host-local", workspaces: [a926Workspace(a926Moved, "invite-links", .ready, created: 1)])
        box = A926Host(hostID: "host-box", workspaces: [ready, moving, moved], chats: [chat])
        lab = A926Host(hostID: "host-lab", workspaces: [])
        suite = "bastion.test.a926.\(UUID().uuidString)"
        root = URL(fileURLWithPath: "/tmp/pw-a926-\(UUID().uuidString.prefix(8))")
        dock = dockHost()
        app = AppModel(
            config: AppConfig(
                enginePath: root.appendingPathComponent("bastiond"), toolPath: root.appendingPathComponent("bastion"),
                hostsFile: root.appendingPathComponent("hosts.json"), localRoot: root),
            tokens: A926Tokens(), defaults: try #require(UserDefaults(suiteName: suite)), dock: dock)
        app.notifier = Notifier(bundleIdentifier: nil, makePoster: { A926QuietPoster() })
        app.appIsActive = { false }
        dock.controller.paletteActions = AppWindow.paletteActions(of: app)
        let url = { (address: String) in URL(string: "ws://\(address):7433/v1/socket") }
        let records = [
            HostRecord(
                id: "rec-local", name: "This Mac", shortName: "Mac", colorHex: "#34d399", endpoint: .local(socketPath: root.appendingPathComponent("s").path),
                deviceID: "device-mac"),
            HostRecord(id: "rec-box", name: "build-box", shortName: "box", colorHex: "#5b8def", endpoint: .webSocket(url: try #require(url("100.64.0.7"))), deviceID: "device-mac"),
            HostRecord(id: "rec-lab", name: "lab-16", shortName: "lab", colorHex: "#f59e0b", endpoint: .webSocket(url: try #require(url("100.64.0.8"))), deviceID: "device-mac"),
        ]
        let (local, box, lab) = (local, box, lab)
        app.dialer = { record in A926Dialer(host: record.id == "rec-local" ? local : record.id == "rec-box" ? box : lab) }
        for record in records { try await app.addHost(record) }
        let app = app
        try await a35Until("the three hosts are ready, with their snapshot and welcome") {
            let entries = app.moveHosts.entries
            return entries.count == 3 && entries.allSatisfy { $0.connected && $0.record.firstHostID != nil }
                && app.work.hosts().allSatisfy { !$0.work.projects.isEmpty }
        }
    }

    func stop() async {
        await app.stop()
        UserDefaults.standard.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }

    /// The views of the window, laid out.
    var window: NSView {
        dock.rootView.layoutSubtreeIfNeeded()
        return dock.rootView
    }

    /// The tab Workspaces shows `build-box`, with `workspaceID` selected there.
    func showBox(selecting workspaceID: String = a926Ready) {
        app.work.show(workspaceID: workspaceID, onHost: "rec-box")
        app.work.selectHost("rec-box")
        dock.showWorkspaces()
    }

    /// The menu that a right click on the view with this identifier opens.
    func rightClickMenu(_ id: String) throws -> NSMenu? {
        let view = try #require(find(window, id))
        let event = try #require(
            NSEvent.mouseEvent(
                with: .rightMouseDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1,
                pressure: 1))
        return view.menu(for: event)
    }

    /// The dialog over the window, if one is there.
    var dialog: NSView? {
        (dock.shownSheet as? SheetOverlay)?.content
    }
}

@MainActor
private func withA926(_ test: @MainActor (A926Bench) async throws -> Void) async throws {
    let bench = try await A926Bench()
    do {
        try await test(bench)
    } catch {
        await bench.stop()
        throw error
    }
    await bench.stop()
}

/// The titles of a menu and of its submenus, in order.
@MainActor
private func a926Titles(_ menu: NSMenu?) -> [String] {
    (menu?.items ?? []).flatMap { [$0.title] + a926Titles($0.submenu) }.filter { !$0.isEmpty }
}

/// Picks the item with this title, in the menu or a submenu, as a click does.
@MainActor
private func a926Pick(_ menu: NSMenu?, _ title: String) -> Bool {
    for (index, item) in (menu?.items ?? []).enumerated() {
        if item.title == title, item.isEnabled {
            menu?.performActionForItem(at: index)
            return true
        }
        if let submenu = item.submenu, a926Pick(submenu, title) { return true }
    }
    return false
}

// MARK: - The machine menus

@MainActor @Test func a926_theTitleBarsChipAndAMachineChipHoldAddAMachineAndTheMoveItems() async throws {
    try await withA926 { bench in
        bench.showBox()
        #expect(bench.dock.rootView.hostChip.host?.id == "rec-box", "the title bar's chip names the host of the workspace")
        // The menu of the title bar's chip: part 8's, in its order.
        let chip = try #require(bench.app.fullHostChipMenu())
        let moves = ["Move to", "lab-16", "Take offline", "Send back to lab-16"]
        #expect(Array(a926Titles(chip).suffix(5)) == moves + ["Add a machine…"])
        #expect(chip.item(withTitle: "Add a machine…")?.identifier?.rawValue == HostChipMenuID.addMachine)

        // A machine at the top of the tab Workspaces: the same menu on a right click.
        let boxMenu = try bench.rightClickMenu(WorkShellID.host("rec-box"))
        #expect(a926Titles(boxMenu) == a926Titles(chip))
        // Another machine's chip: "Add a machine…", and no move of a workspace that is not on it.
        let labMenu = try bench.rightClickMenu(WorkShellID.host("rec-lab"))
        #expect(a926Titles(labMenu).last == "Add a machine…" && !a926Titles(labMenu).contains("Take offline"))
        // A left click still shows that machine's workspaces.
        (find(bench.window, WorkShellID.host("rec-lab")) as? NSButton)?.performClick(nil)
        #expect(bench.app.work.currentHostID == "rec-lab")
        bench.app.work.selectHost("rec-box")

        // A pick in the machine's menu opens the move sheet over the dock window.
        #expect(a926Pick(boxMenu, "Take offline"))
        let sheet = try #require(bench.app.moves.sheet)
        #expect(sheet.sourceName == "build-box" && sheet.targetName == "This Mac" && sheet.workspaceName == "tie-break")
        #expect(bench.dialog is MoveSheet && text(bench.window, MoveSheetID.heading) == "Move tie-break to This Mac?")
        bench.app.moves.send(.close)
        #expect(bench.dialog == nil)

        // "Add a machine…" of a machine's chip opens its sheet.
        #expect(a926Pick(try bench.rightClickMenu(WorkShellID.host("rec-lab")), "Add a machine…"))
        #expect(bench.app.addMachineSheetIsOpen && bench.dialog is AddMachineSheet)
        #expect(text(bench.window, AddMachineID.heading) == "Add a machine")
        bench.app.closeAddMachine()
        #expect(bench.dialog == nil)
    }
}

// MARK: - The command bar

@MainActor @Test func a926_theBarsTwoCommandsOpenTheSameSheets() async throws {
    try await withA926 { bench in
        bench.showBox()
        let controller = bench.dock.controller
        @MainActor func command(_ title: String) -> PaletteItem? {
            controller.openPalette(">", animated: false)
            return controller.palette.items.first { $0.label == title }
        }
        // "Machines: Add a machine…": the sheet of the machine's menu.
        let add = try #require(command("Machines: Add a machine…"))
        add.run()
        #expect(!controller.palette.isOpen && bench.app.addMachineSheetIsOpen && bench.dialog is AddMachineSheet)
        bench.app.closeAddMachine()

        // "Workspace: Move to another machine…": the places of the machine's menu, in its order, as a second step.
        let move = try #require(command("Workspace: Move to another machine…"))
        move.run()
        #expect(controller.palette.isOpen && controller.palette.items.map(\.label) == ["lab-16", "Take offline", "Send back to lab-16"])
        let offline = try #require(controller.palette.items.first { $0.label == "Take offline" })
        offline.run()
        #expect(!controller.palette.isOpen)
        let sheet = try #require(bench.app.moves.sheet)
        #expect(sheet.targetName == "This Mac" && sheet.workspaceName == "tie-break" && bench.dialog is MoveSheet)

        // While a sheet is open, no move can start: the command is not offered.
        #expect(command("Workspace: Move to another machine…") == nil)
        controller.palette.close()
        bench.app.moves.send(.close)

        // A workspace that moved cannot move: no command either.
        bench.showBox(selecting: a926Moved)
        #expect(command("Workspace: Move to another machine…") == nil)
        #expect(command("Machines: Add a machine…") != nil)
        controller.palette.close()
    }
}

// MARK: - The rows

@MainActor @Test func a926_theMovingAndMovedRowsInTheWebsList() async throws {
    try await withA926 { bench in
        bench.showBox()
        let window = bench.window
        // Their second line, in the web's `mute`.
        #expect(text(window, WorkID.rowDetail(a926Moving)) == "Moving")
        #expect(text(window, WorkID.rowDetail(a926Moved)) == "On This Mac")
        for id in [a926Moving, a926Moved] {
            #expect(close((find(window, WorkID.rowDetail(id)) as? NSTextField)?.textColor, Theme.List.mute))
            // The name of a read-only row is in `faint`, the others are not.
            #expect(close((find(window, WorkID.rowName(id)) as? NSTextField)?.textColor, Theme.List.faint))
        }
        #expect(!close((find(window, WorkID.rowName(a926Ready)) as? NSTextField)?.textColor, Theme.List.faint))
        // The row that moves has the turning arc in its mark's slot; the one that moved has no mark.
        let mark = try #require(find(window, WorkID.mark(a926Moving)))
        #expect(mark.accessibilityLabel() == AgentDot.working.label && (mark.layer?.sublayers?.count ?? 0) == 2)
        #expect(find(window, WorkID.mark(a926Moved)) == nil)
    }
}

@MainActor @Test func a926_aRightClickOnAMovedRowShowsItsTwoItemsWhichDoWhatPartEightsDo() async throws {
    try await withA926 { bench in
        bench.showBox()
        let menu = try bench.rightClickMenu(WorkID.row(a926Moved))
        #expect(a926Titles(menu) == ["Show on This Mac", "Remove the old copy…"])

        // "Remove the old copy…": part 8's sheet over the dock window.
        #expect(a926Pick(menu, "Remove the old copy…"))
        #expect(bench.dialog is OldCopyView && text(bench.window, OldCopyID.heading) == "Remove the old copy of invite-links?")
        (find(bench.window, OldCopyID.cancel) as? NSButton)?.performClick(nil)
        #expect(bench.dialog == nil)

        // "Show on This Mac": the workspace where it moved.
        #expect(a926Pick(try bench.rightClickMenu(WorkID.row(a926Moved)), "Show on This Mac"))
        #expect(bench.app.work.selected?.hostID == "rec-local" && bench.app.work.selected?.workspace.workspaceID == a926Moved)

        // A row that can move has part 8's move items for its own workspace, selected or not.
        bench.showBox(selecting: a926Moved)
        let ready = try bench.rightClickMenu(WorkID.row(a926Ready))
        // CONTRACTS-2.md 6.7 (2 Dec 2026): "Rename…" comes first.
        #expect(a926Titles(ready) == ["Rename…", "Move to", "lab-16", "Take offline", "Send back to lab-16"])
        #expect(a926Pick(ready, "Send back to lab-16"))
        #expect(bench.app.moves.sheet?.workspaceName == "tie-break" && bench.app.moves.sheet?.targetName == "lab-16")
        bench.app.moves.send(.close)
        // A row that moves has none.
        #expect(try bench.rightClickMenu(WorkID.row(a926Moving)) == nil)
    }
}

@MainActor @Test func a926_selectingAMovedRowShowsItsChatsReadOnly() async throws {
    try await withA926 { bench in
        bench.showBox()
        (find(bench.window, WorkID.row(a926Moved)) as? NSButton)?.performClick(nil)
        #expect(bench.app.work.selected?.workspace.workspaceID == a926Moved && bench.app.work.selected?.hostID == "rec-box")
        try await a35Until("the chat of the moved workspace has its tab") { bench.dock.dockView.panel(DockChatHost.panelID(a926Chat)) != nil }
        // Read-only (7.12): the dock's "+" makes no chat and no terminal there.
        let plus = try #require(bench.dock.plusSource)
        #expect(plus.agents() == nil && plus.machines() == nil)
        // Its title bar says where it is.
        #expect(bench.dock.rootView.hostChip.host?.id == "rec-box")
    }
}
