import AppKit
import Foundation
import BastionKit
import Testing

@testable import BastionMacUI

// Card A806, the builder's tests: the move wired into the app
// (CONTRACTS-8.md section 9, 3.4, 7.1, 7.8, 7.12). An `AppModel` joined to
// two hosts in memory that the test scripts, as the wiring tests of part 6
// do (`A35Support.swift`): the Local engine of this Mac and `build-box`.
// Each speaks protocol 2 with its own `Welcome.host_id` and features. The
// window is never shown. "Add a machine" is not here: card A802 is not built
// (the lead's last trap of card A806). Card A926: the window is the dock
// (`dockHost()`, as card A920 moved design 15's tests); its views are in its
// title bar and dock (`window`), and every assertion is the one of A806.

private let a806W = "11111111-2222-4333-8444-555555555555"

/// A host in memory: a welcome of protocol 2 with its host ID and features,
/// a snapshot with its workspaces, and the answers that the test scripts
/// (`done` for any other command). It keeps every command, and holds the
/// ones the test asks it to hold.
private actor A806Host {
    private struct Link {
        var queue: [Data?] = []
        var waiter: CheckedContinuation<Data?, Never>?
        var open = true
    }

    private var links: [Int: Link] = [:]
    private var newest = 0
    private var hostHandle: UInt32 = 0
    private var hostSeq: UInt64 = 0
    private let hostID: String
    private let features: [String]
    private let snapshot: BNHostSnapshot
    private(set) var commands: [BNCommand] = []
    private var answer: @Sendable (BNCommand) -> BNCommandResult.OneOf_Result? = { _ in nil }
    private var held: [(link: Int, command: BNCommand)] = []
    private var holds: @Sendable (BNCommand) -> Bool = { _ in false }

    init(hostID: String, features: [String], workspaces: [BNWorkspace]) {
        self.hostID = hostID
        self.features = features
        var project = BNProject()
        project.projectID = "p1"
        project.name = "fitfight"
        project.kind = .git
        var snapshot = BNHostSnapshot()
        snapshot.projects = [project]
        snapshot.workspaces = workspaces
        self.snapshot = snapshot
    }

    func set(answer: @escaping @Sendable (BNCommand) -> BNCommandResult.OneOf_Result?) { self.answer = answer }

    func hold(_ which: @escaping @Sendable (BNCommand) -> Bool) { holds = which }

    func release() {
        holds = { _ in false }
        for item in held { reply(to: item.command, on: item.link) }
        held = []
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

    /// A workspace as an event of the `host` stream says it now.
    func upsert(_ workspace: BNWorkspace) {
        hostSeq += 1
        var message = BNHostMessage()
        message.hostEvent.handle = hostHandle
        message.hostEvent.seq = hostSeq
        message.hostEvent.event = .workspaceUpserted(workspace)
        if let frame = try? FrameCodec.encode(message) { push(newest, frame) }
    }

    private func reply(to command: BNCommand, on link: Int) {
        var reply = BNHostMessage()
        reply.commandResult.commandID = command.commandID
        reply.commandResult.result = answer(command) ?? .done(BNDone())
        if let frame = try? FrameCodec.encode(reply) { push(link, frame) }
    }

    func received(_ link: Int, _ frame: Data) throws {
        guard links[link]?.open == true else { throw TransportError.notConnected("cut") }
        guard case .message(let message)? = try? FrameCodec.decodeFromClient(frame) else { return }
        var reply = BNHostMessage()
        switch message.body {
        case .hello:
            reply.welcome.protocol = 2
            reply.welcome.hostID = hostID
            reply.welcome.features = features
        case .ping(let ping):
            reply.pong.nonce = ping.nonce
        case .subscribe(let subscribe):
            guard subscribe.stream == "host" else { return }
            hostHandle = subscribe.handle
            hostSeq = 0
            reply.resumeReset.handle = subscribe.handle
            reply.resumeReset.reason = .snapshotOnly
            reply.resumeReset.host.seq = 0
            reply.resumeReset.host.snapshot = snapshot
        case .command(let command):
            commands.append(command)
            if holds(command) {
                held.append((link, command))
                return
            }
            self.reply(to: command, on: link)
            return
        default:
            return
        }
        if let frame = try? FrameCodec.encode(reply) { push(link, frame) }
    }
}

private struct A806Dialer: TransportDialer {
    let host: A806Host

    func dial() async throws -> any Transport {
        A806Transport(host: host, link: await host.accept())
    }
}

private struct A806Transport: Transport {
    let host: A806Host
    let link: Int

    func send(_ frame: Data) async throws { try await host.received(link, frame) }
    func receive() async throws -> Data? { await host.next(link) }
    func close() async { await host.cut(link) }
}

private struct A806Tokens: TokenStore {
    func token(forHost hostID: String) throws -> String? { "token" }
    func setToken(_ token: String?, forHost hostID: String) throws {}
}

@MainActor
private final class A806QuietPoster: NotificationPoster {
    var onOpen: (@MainActor (_ chatID: String, _ workspaceID: String) -> Void)?
    func requestPermission() {}
    func post(id: String, notification: ChatNotification) {}
}

private func a806Workspace(_ state: BNWorkspaceState, step: BNWorkspaceStep = .unspecified, moveID: String = "") -> BNWorkspace {
    var workspace = BNWorkspace()
    workspace.workspaceID = a806W
    workspace.projectID = "p1"
    workspace.name = "tie-break"
    workspace.branch = "marc/tie-break"
    workspace.state = state
    workspace.step = step
    workspace.moveID = moveID
    return workspace
}

/// The app with the Local engine ("This Mac", `host-local`) and `build-box`
/// (`host-box`), each a host in memory.
@MainActor
private final class A806Bench {
    let app: AppModel
    /// Card A926. The window of the app: the dock.
    let dock: DockAppHost
    let local: A806Host
    let box: A806Host
    let localRecord: HostRecord
    let boxRecord: HostRecord
    private let suite: String
    private let root: URL

    init(
        localFeatures: [String] = ["terminals", "workspaces", "move"], boxFeatures: [String] = ["terminals", "workspaces", "move"],
        localWorkspaces: [BNWorkspace] = [], boxWorkspaces: [BNWorkspace] = []
    ) async throws {
        local = A806Host(hostID: "host-local", features: localFeatures, workspaces: localWorkspaces)
        box = A806Host(hostID: "host-box", features: boxFeatures, workspaces: boxWorkspaces)
        suite = "bastion.test.a806.\(UUID().uuidString)"
        root = URL(fileURLWithPath: "/tmp/pw-a806-\(UUID().uuidString.prefix(8))")
        dock = dockHost()
        app = AppModel(
            config: AppConfig(
                enginePath: root.appendingPathComponent("bastiond"), toolPath: root.appendingPathComponent("bastion"),
                hostsFile: root.appendingPathComponent("hosts.json"), localRoot: root),
            tokens: A806Tokens(), defaults: try #require(UserDefaults(suiteName: suite)), dock: dock)
        app.notifier = Notifier(bundleIdentifier: nil, makePoster: { A806QuietPoster() })
        app.appIsActive = { false }
        localRecord = HostRecord(
            id: "rec-local", name: "This Mac", shortName: "Mac", colorHex: "#34d399", endpoint: .local(socketPath: root.appendingPathComponent("s").path),
            deviceID: "device-mac")
        boxRecord = HostRecord(
            id: "rec-box", name: "build-box", shortName: "box", colorHex: "#5b8def",
            endpoint: .webSocket(url: try #require(URL(string: "ws://100.64.0.7:7433/v1/socket"))), deviceID: "device-mac")
        let (local, box) = (local, box)
        app.dialer = { record in A806Dialer(host: record.id == "rec-local" ? local : box) }
        try await app.addHost(localRecord)
        try await app.addHost(boxRecord)
        let app = app
        try await a35Until("both hosts are ready, with their snapshot and welcome") {
            let entries = app.moveHosts.entries
            return entries.count == 2 && entries.allSatisfy { $0.connected && $0.record.firstHostID != nil }
                && app.work.hosts().allSatisfy { !$0.work.projects.isEmpty }
        }
    }

    func stop() async {
        await app.stop()
        UserDefaults.standard.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }

    /// Card A926. The views of the window, laid out: the title bar, the
    /// dock with its tab Workspaces (the bar of a workspace sits at its
    /// foot), and a sheet over them. Design 15's window was `app.shell`.
    var window: NSView {
        dock.rootView.layoutSubtreeIfNeeded()
        return dock.rootView
    }

    /// The menu of the host chip of the header, for the workspace shown on `recordID`.
    func chipMenu(showing recordID: String) throws -> NSMenu {
        app.work.show(workspaceID: a806W, onHost: recordID)
        #expect(app.host.model.headerHostID == recordID)
        return try #require(app.fullHostChipMenu())
    }

    func commands(_ host: A806Host) async -> [BNCommand.OneOf_Body] {
        await host.commands.compactMap(\.body)
    }
}

@MainActor
private func withA806(_ bench: A806Bench, _ test: @MainActor (A806Bench) async throws -> Void) async throws {
    do {
        try await test(bench)
    } catch {
        await bench.stop()
        throw error
    }
    await bench.stop()
}

/// Picks the menu item with this title, in the menu or a submenu, as a click does.
@MainActor
private func a806Pick(_ menu: NSMenu, _ title: String) -> Bool {
    for (index, item) in menu.items.enumerated() {
        if item.title == title {
            menu.performActionForItem(at: index)
            return true
        }
        if let submenu = item.submenu, a806Pick(submenu, title) { return true }
    }
    return false
}

@MainActor
private func a806Titles(_ menu: NSMenu) -> [String] {
    menu.items.flatMap { [$0.title] + ($0.submenu.map(a806Titles) ?? []) }.filter { !$0.isEmpty }
}

@MainActor
private func a806Text(_ root: NSView, _ id: String) -> String? {
    (find(root, id) as? NSTextField)?.stringValue
}

/// The preview of the source and the check of the target: nothing lacks.
private func a806CheckAnswers(_ command: BNCommand) -> BNCommandResult.OneOf_Result? {
    switch command.body {
    case .previewMove:
        var preview = BNMovePreview()
        preview.bytes = 10
        preview.head.workspaceID = a806W
        preview.head.name = "tie-break"
        return .movePreview(preview)
    case .moveInBegin(let begin) where begin.checkOnly:
        return .moveInStatus(BNMoveInStatus())
    default:
        return nil
    }
}

private func a806Manifest() -> BNMoveManifest {
    var manifest = BNMoveManifest()
    manifest.moveID = "move-1"
    manifest.workspaceID = a806W
    manifest.name = "tie-break"
    var file = BNMoveFile()
    file.name = "worktree.pack"
    file.bytes = 10
    manifest.files = [file]
    manifest.bytes = 10
    return manifest
}

// MARK: - The tests

@MainActor @Test func a806_welcomeFeaturesReachMoveHosts() async throws {
    // `build-box` is a host of an older part: its welcome has no `move`.
    let bench = try await A806Bench(boxFeatures: ["terminals", "workspaces"], boxWorkspaces: [a806Workspace(.ready)])
    try await withA806(bench) { bench in
        let hosts = bench.app.moveHosts
        #expect(hosts.entries.map(\.record.id) == ["rec-local", "rec-box"], "in the order of the host file")
        #expect(hosts.entries.map(\.features) == [["terminals", "workspaces", "move"], ["terminals", "workspaces"]])
        #expect(hosts.record(forHostID: "host-local")?.id == "rec-local", "the welcome names the Local engine, which keeps no first host ID")
        #expect(hosts.record(forHostID: "host-box")?.id == "rec-box")
        #expect(hosts.menuHosts.map(\.hasMove) == [true, false])
        #expect(hosts.takeOfflineTarget(from: "rec-box")?.id == "rec-local")

        // A workspace of a host with no `move` gets no move item (3.4).
        let menu = try bench.chipMenu(showing: "rec-box")
        #expect(!a806Titles(menu).contains("Take offline") && !a806Titles(menu).contains("Move to"))
        #expect(menu.item(withTitle: "Add a machine…") != nil, "card A806b wires it (lead, 19 Nov)")
    }
}

@MainActor @Test func a806_takeOfflineOpensTheSheetWithTheLocalEngine() async throws {
    let bench = try await A806Bench(boxWorkspaces: [a806Workspace(.ready)])
    try await withA806(bench) { bench in
        await bench.box.set(answer: a806CheckAnswers)
        await bench.local.set(answer: a806CheckAnswers)
        let menu = try bench.chipMenu(showing: "rec-box")
        #expect(a806Titles(menu).contains("Take offline"))
        #expect(a806Pick(menu, "Take offline"))

        let sheet = try #require(bench.app.moves.sheet)
        #expect(sheet.sourceName == "build-box" && sheet.targetName == "This Mac")
        #expect(find(bench.window, MoveSheetID.heading) != nil, "the move sheet is over the window")
        try await a35Until("the check of both hosts") { bench.app.moves.sheet?.phase == .ready }
        let previews = await bench.commands(bench.box).compactMap { if case .previewMove(let preview) = $0 { preview.workspaceID } else { nil } }
        #expect(previews.contains(a806W), "the source is build-box")
        let begins = await bench.commands(bench.local).compactMap { if case .moveInBegin(let begin) = $0 { begin.checkOnly } else { nil } }
        #expect(begins == [true], "the target is the Local engine: a check that changes nothing")

        // "Cancel" before "Move" closes the sheet, and it leaves the window.
        bench.app.moves.send(.close)
        #expect(bench.app.moves.sheet == nil && find(bench.window, MoveSheetID.heading) == nil)
    }
}

@MainActor @Test func a806_theBarOfAMovingWorkspaceShowsTheBytesWhileTheMoveRunsHere() async throws {
    let bench = try await A806Bench(boxWorkspaces: [a806Workspace(.ready)])
    try await withA806(bench) { bench in
        // The source reads 4 bytes at a time; the target holds what it was given.
        await bench.box.set { command in
            switch command.body {
            case .moveOutPrepare: return .moveManifest(a806Manifest())
            case .moveRead(let read):
                var chunk = BNMoveChunk()
                chunk.file = read.file
                chunk.offset = read.offset
                chunk.data = Data(repeating: 7, count: Int(min(4, 10 - read.offset)))
                return .moveChunk(chunk)
            case .moveOutFinish: return .workspace(a806Workspace(.moved))
            default: return a806CheckAnswers(command)
            }
        }
        await bench.local.set { command in
            switch command.body {
            case .moveInBegin(let begin) where !begin.checkOnly:
                var status = BNMoveInStatus()
                status.moveID = "move-1"
                var file = BNMoveFileStatus()
                file.name = "worktree.pack"
                status.files = [file]
                return .moveInStatus(status)
            case .moveWrite(let write):
                var written = BNMoveWritten()
                written.file = write.file
                written.received = write.offset + UInt64(write.data.count)
                written.written = true
                return .moveWritten(written)
            case .moveInFinish: return .workspace(a806Workspace(.ready))
            default: return a806CheckAnswers(command)
            }
        }
        // The second chunk waits: the target holds 4 of 10 bytes meanwhile.
        await bench.local.hold { if case .moveWrite(let write) = $0.body { write.offset == 4 } else { false } }

        let menu = try bench.chipMenu(showing: "rec-box")
        #expect(a806Pick(menu, "Take offline"))
        try await a35Until("the check") { bench.app.moves.sheet?.phase == .ready }
        bench.app.moves.send(.move)
        try await a35Until("the second chunk is on its way") {
            await bench.commands(bench.local).contains { if case .moveWrite(let write) = $0 { write.offset == 4 } else { false } }
        }
        // The owner hides the sheet; the source says the workspace is moving.
        bench.app.moves.send(.close)
        await bench.box.upsert(a806Workspace(.moving, step: .moveOut, moveID: "move-1"))
        try await a35Until("the bar of the move with its bytes") {
            a806Text(bench.window, MoveBarID.text) == "Moving to This Mac…"
                && find(bench.window, MoveBarID.bar)?.accessibilityValue() as? String == "40 percent"
        }
        #expect(find(bench.window, MoveBarID.goOn) == nil && find(bench.window, MoveBarID.cancelMove) == nil, "it runs here: no button")
        // A workspace in MOVING has no move item.
        #expect(!a806Titles(try bench.chipMenu(showing: "rec-box")).contains("Take offline"))

        await bench.local.release()
        try await a35Until("the source is finished") {
            await bench.commands(bench.box).contains { if case .moveOutFinish = $0 { true } else { false } }
        }
        await bench.box.upsert(a806Workspace(.moved))
        try await a35Until("the run ended and the bar is gone") {
            bench.app.moveRunning == nil && find(bench.window, MoveBarID.text) == nil
        }
    }
}

@MainActor @Test func a806_aSourceRowWhoseTargetIsNotKnownShowsMovingWithNoButton() async throws {
    // A row with no `moved_to_host_id`, and no run of this app: the target is not known (7.9).
    let bench = try await A806Bench(boxWorkspaces: [a806Workspace(.moving, step: .moveOut, moveID: "move-9")])
    try await withA806(bench) { bench in
        bench.app.work.show(workspaceID: a806W, onHost: "rec-box")
        try await a35Until("the bar") { a806Text(bench.window, MoveBarID.text) == "Moving" }
        #expect(find(bench.window, MoveBarID.goOn) == nil && find(bench.window, MoveBarID.cancelMove) == nil)
        #expect(bench.app.work.sections.flatMap(\.projects).flatMap(\.rows).first?.detail == "Moving")
    }
}

@MainActor @Test func a806_removeTheOldCopyTypesTheNameThenAsksAgainForAChangedCopy() async throws {
    var moved = a806Workspace(.moved)
    moved.movedToHostID = "host-local"
    let bench = try await A806Bench(boxWorkspaces: [moved])
    try await withA806(bench) { bench in
        let deletes = Shared(0)
        await bench.box.set { command in
            guard case .deleteWorkspace = command.body else { return nil }
            deletes.value += 1
            guard deletes.value == 1 else { return nil }
            var error = BNError()
            error.code = .failedPrecondition
            error.message = "the old copy changed after the move: 3 files"
            return .error(error)
        }
        let menu = try bench.chipMenu(showing: "rec-box")
        #expect(bench.app.work.sections.flatMap(\.projects).flatMap(\.rows).first?.detail == "On This Mac")
        #expect(menu.item(withTitle: "Show on This Mac")?.isEnabled == true)
        #expect(menu.item(withTitle: "Take offline") == nil, "a MOVED workspace does not move")
        #expect(a806Pick(menu, "Remove the old copy…"))
        #expect(a806Text(bench.window, OldCopyID.heading) == "Remove the old copy of tie-break?")

        @MainActor func type(_ id: String) throws {
            let field = try #require(find(bench.window, id) as? NSTextField)
            field.stringValue = "tie-break"
            NotificationCenter.default.post(name: NSControl.textDidChangeNotification, object: field)
        }
        try type(OldCopyID.name)
        (find(bench.window, OldCopyID.remove) as? NSButton)?.performClick(nil)
        try await a35Until("the second question") { a806Text(bench.window, OldCopyID.second)?.isEmpty == false }
        #expect(a806Text(bench.window, OldCopyID.second)?.hasPrefix("3 files of the old copy changed") == true)
        try type(OldCopyID.nameAgain)
        (find(bench.window, OldCopyID.remove) as? NSButton)?.performClick(nil)
        try await a35Until("the sheet closed") { find(bench.window, OldCopyID.heading) == nil }

        let sent = await bench.commands(bench.box).compactMap { if case .deleteWorkspace(let delete) = $0 { delete } else { nil } }
        #expect(sent.map(\.name) == ["tie-break", "tie-break"] && sent.map(\.workspaceID) == [a806W, a806W])
        #expect(sent.map(\.evenIfChanged) == [false, true])
    }
}

@MainActor @Test func a806_tryAgainSendsMoveInFinishWithANewCommandThenFinishesTheSource() async throws {
    var stopped = a806Workspace(.moving, step: .moveIn, moveID: "move-1")
    stopped.cameFromHostID = "host-box"
    stopped.error.code = .failedPrecondition
    stopped.error.message = "the clone failed"
    let bench = try await A806Bench(localWorkspaces: [stopped], boxWorkspaces: [a806Workspace(.moving, step: .moveOut, moveID: "move-1")])
    try await withA806(bench) { bench in
        let finishes = Shared(0)
        await bench.local.set { command in
            switch command.body {
            case .moveInFinish:
                finishes.value += 1
                guard finishes.value > 1 else {
                    var error = BNError()
                    error.code = .failedPrecondition
                    error.message = "the clone failed again"
                    return .error(error)
                }
                return .workspace(a806Workspace(.ready))
            case .moveInBegin:
                var status = BNMoveInStatus()
                status.moveID = "move-1"
                status.state = .finished
                return .moveInStatus(status)
            default: return nil
            }
        }
        await bench.box.set { command in
            switch command.body {
            case .moveOutPrepare: .moveManifest(a806Manifest())
            case .moveOutFinish: .workspace(a806Workspace(.moved))
            default: nil
            }
        }
        bench.app.work.show(workspaceID: a806W, onHost: "rec-local")
        try await a35Until("the bar of the target") { a806Text(bench.window, MoveBarID.text) == "The move stopped: the clone failed" }
        (find(bench.window, MoveBarID.tryAgain) as? NSButton)?.performClick(nil)
        try await a35Until("the refusal shows as it came") { bench.app.lastNotice == "the clone failed again" }
        (find(bench.window, MoveBarID.tryAgain) as? NSButton)?.performClick(nil)
        try await a35Until("the source got move_out_finish") {
            await bench.commands(bench.box).contains { if case .moveOutFinish = $0 { true } else { false } }
        }
        let sent = await bench.local.commands.filter { if case .moveInFinish = $0.body { true } else { false } }
        #expect(sent.count == 2)
        #expect(Set(sent.map(\.commandID)).count == 2, "each try is a new command")
        #expect(sent.allSatisfy { if case .moveInFinish(let finish) = $0.body { finish.moveID == "move-1" } else { false } })
    }
}

/// The source row of a move that this app does not remember (it restarted
/// during the move): the prepare named the target (7.3 step 1).
private func a806SourceAfterRestart() -> BNWorkspace {
    var source = a806Workspace(.moving, step: .moveOut, moveID: "move-1")
    source.movedToHostID = "host-local"
    return source
}

@MainActor @Test func a806_afterARestartTheSourceRowGoesOnToItsTarget() async throws {
    let bench = try await A806Bench(boxWorkspaces: [a806SourceAfterRestart()])
    try await withA806(bench) { bench in
        await bench.box.set { command in
            switch command.body {
            case .moveOutPrepare: .moveManifest(a806Manifest())
            case .moveOutFinish: .workspace(a806Workspace(.moved))
            default: nil
            }
        }
        await bench.local.set { command in
            guard case .moveInBegin = command.body else { return nil }
            var status = BNMoveInStatus()
            status.moveID = "move-1"
            status.state = .finished
            return .moveInStatus(status)
        }
        bench.app.work.show(workspaceID: a806W, onHost: "rec-box")
        try await a35Until("the bar offers both") {
            find(bench.window, MoveBarID.goOn) != nil && find(bench.window, MoveBarID.cancelMove) != nil
        }
        #expect(a806Text(bench.window, MoveBarID.text) == "Moving")
        (find(bench.window, MoveBarID.goOn) as? NSButton)?.performClick(nil)
        try await a35Until("the source is finished") {
            await bench.commands(bench.box).contains { if case .moveOutFinish = $0 { true } else { false } }
        }
        let prepares = await bench.commands(bench.box).compactMap { if case .moveOutPrepare(let prepare) = $0 { prepare } else { nil } }
        #expect(prepares.map(\.targetHostID) == ["host-local"] && prepares.map(\.workspaceID) == [a806W])
        let begins = await bench.commands(bench.local).compactMap { if case .moveInBegin(let begin) = $0 { begin } else { nil } }
        #expect(begins.map(\.manifest.moveID) == ["move-1"] && begins.allSatisfy { !$0.checkOnly })
    }
}

@MainActor @Test func a806_cancelTheMoveFromTheBarAsksTheTargetFirst() async throws {
    let bench = try await A806Bench(boxWorkspaces: [a806SourceAfterRestart()])
    try await withA806(bench) { bench in
        let order = Shared<[String]>([])
        await bench.box.set { command in
            if case .moveCancel(let cancel) = command.body { order.change { $0.append("box \(cancel.moveID)") } }
            return nil
        }
        await bench.local.set { command in
            if case .moveCancel(let cancel) = command.body { order.change { $0.append("local \(cancel.moveID)") } }
            return nil
        }
        bench.app.work.show(workspaceID: a806W, onHost: "rec-box")
        try await a35Until("the bar offers Cancel") { find(bench.window, MoveBarID.cancelMove) != nil }
        (find(bench.window, MoveBarID.cancelMove) as? NSButton)?.performClick(nil)
        try await a35Until("both hosts cancelled") { order.value.count == 2 }
        #expect(order.value == ["local move-1", "box move-1"], "the target first, the source only after its done (7.9)")
    }
}
