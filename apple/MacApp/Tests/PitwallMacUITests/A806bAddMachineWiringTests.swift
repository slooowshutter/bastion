import AppKit
import Foundation
import PitwallKit
import Testing
import os

@testable import PitwallMacUI

// Card A806b, the builder's tests: "Add a machine…" wired into the app
// (CONTRACTS-8.md 5.5, 5.2). An `AppModel` joined to hosts in memory that
// the test scripts, as the wiring tests of part 6 do. The tool is a shell
// script that prints the lines of 4.5: never a real ssh, never the real
// `pitwall`. The window is never shown. Card A926: the window is the dock
// (`dockHost()`, as card A920 moved design 15's tests); the sheet is the
// one over its title bar and dock, and every assertion is the one of A806b.

private let a806bToken = String(repeating: "5e", count: 32)
private let a806bDevice = "6f1c2d3e-4b5a-4c6d-8e7f-90a1b2c3d4e5"
private let a806bWorkspace = "11111111-2222-4333-8444-555555555555"

/// A host in memory: protocol 2, a snapshot with one workspace, `done` for every command.
private actor A806bHost {
    private struct Link {
        var queue: [Data?] = []
        var waiter: CheckedContinuation<Data?, Never>?
        var open = true
    }

    private var links: [Int: Link] = [:]
    private var newest = 0
    private let snapshot: PWHostSnapshot

    init() {
        var project = PWProject()
        project.projectID = "p1"
        project.name = "fitfight"
        project.kind = .git
        var workspace = PWWorkspace()
        workspace.workspaceID = a806bWorkspace
        workspace.projectID = "p1"
        workspace.name = "tie-break"
        workspace.branch = "marc/tie-break"
        workspace.state = .ready
        var snapshot = PWHostSnapshot()
        snapshot.projects = [project]
        snapshot.workspaces = [workspace]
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
        var reply = PWHostMessage()
        switch message.body {
        case .hello:
            reply.welcome.protocol = 2
            reply.welcome.hostID = "host-id"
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
            reply.commandResult.commandID = command.commandID
            reply.commandResult.result = .done(PWDone())
        default:
            return
        }
        if let frame = try? FrameCodec.encode(reply) { push(link, frame) }
    }
}

private struct A806bDialer: TransportDialer {
    let host: A806bHost
    func dial() async throws -> any Transport { A806bTransport(host: host, link: await host.accept()) }
}

private struct A806bTransport: Transport {
    let host: A806bHost
    let link: Int
    func send(_ frame: Data) async throws { try await host.received(link, frame) }
    func receive() async throws -> Data? { await host.next(link) }
    func close() async { await host.cut(link) }
}

/// A token store in memory that keeps what it was given.
private final class A806bTokens: TokenStore, Sendable {
    private let stored = OSAllocatedUnfairLock(initialState: [String: String]())
    func token(forHost hostID: String) throws -> String? { stored.withLock { $0[hostID] } }
    func setToken(_ token: String?, forHost hostID: String) throws { stored.withLock { $0[hostID] = token } }
}

@MainActor
private final class A806bQuietPoster: NotificationPoster {
    var onOpen: (@MainActor (_ chatID: String, _ workspaceID: String) -> Void)?
    func requestPermission() {}
    func post(id: String, notification: ChatNotification) {}
}

/// What the scripted tool does.
private struct A806bScript {
    /// The address that the probe sees.
    var address = "100.64.0.9"
    /// The install runs until it is killed (it writes its process ID to `pidFile` first).
    var hang = false
}

@MainActor
private final class A806bBench {
    let app: AppModel
    /// Card A926. The window of the app: the dock.
    let dock: DockAppHost
    let tokens = A806bTokens()
    let folder: URL
    let hostsFile: URL
    let pidFile: URL
    let localRecord: HostRecord
    /// The records that the app dialed, in order.
    let dialed = Shared<[String]>([])
    /// What the tool logged and printed to the standard error.
    let toolLog = Shared<[String]>([])
    private let suite: String

    init(script: A806bScript = A806bScript(), known: [HostRecord] = []) async throws {
        suite = "pitwall.test.a806b.\(UUID().uuidString)"
        folder = URL(fileURLWithPath: "/tmp/pw-a806b-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        hostsFile = folder.appendingPathComponent("hosts.json")
        pidFile = folder.appendingPathComponent("pid")
        dock = dockHost()
        app = AppModel(
            config: AppConfig(
                enginePath: folder.appendingPathComponent("pitwalld"), toolPath: folder.appendingPathComponent("pitwall"),
                hostsFile: hostsFile, localRoot: folder),
            tokens: tokens, defaults: try #require(UserDefaults(suiteName: suite)), dock: dock)
        app.notifier = Notifier(bundleIdentifier: nil, makePoster: { A806bQuietPoster() })
        app.appIsActive = { false }
        localRecord = HostRecord(
            id: "rec-local", name: "This Mac", shortName: "Mac", colorHex: "#34d399",
            endpoint: .local(socketPath: folder.appendingPathComponent("s").path), deviceID: a806bDevice)
        try HostRecordFile(url: hostsFile).save([localRecord] + known)

        let program = folder.appendingPathComponent("fake-pitwall")
        try Self.script(script, pidFile: pidFile).write(to: program, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
        let log = toolLog
        app.machineTool = MachineTool(program: program, log: { line in log.change { $0.append(line) } })

        let dialed = dialed
        let box = A806bHost()
        app.dialer = { record in
            dialed.change { $0.append(record.id) }
            return A806bDialer(host: box)
        }
        try tokens.setToken("local-token", forHost: localRecord.id)
        try await app.addHost(localRecord)
        for record in known {
            try tokens.setToken("old-token", forHost: record.id)
            try await app.addHost(record)
        }
        let app = app
        try await a35Until("the hosts are ready") {
            app.moveHosts.entries.count == 1 + known.count && app.moveHosts.entries.allSatisfy(\.connected)
                && app.work.hosts().allSatisfy { !$0.work.projects.isEmpty }
        }
        dialed.change { $0 = [] }
    }

    private static func script(_ script: A806bScript, pidFile: URL) -> String {
        let credential =
            "{\"kind\":\"credential\",\"name\":\"newbox\",\"url\":\"ws://\(script.address):7433/v1/socket\",\"device_id\":\"\(a806bDevice)\",\"token\":\"\(a806bToken)\"}"
        let end =
            "{\"kind\":\"end\",\"ready\":true,\"os\":\"linux\",\"arch\":\"arm64\",\"host_name\":\"newbox\",\"address\":\"\(script.address)\",\"engine\":\"\"}"
        return """
            #!/bin/bash
            echo "tool: $*" >&2
            case "$2" in
            probe)
              echo '{"kind":"check","name":"ssh","ok":true,"required":true,"value":"ok","text":"ssh works","command":""}'
              echo '\(end)'
              ;;
            install)
              echo '{"kind":"step","name":"root","state":"ok","text":"","command":""}'
              \(script.hang ? "echo $$ > '\(pidFile.path)'; exec sleep 60" : "")
              if [ "$4" != "--update" ]; then echo '\(credential)'; fi
              echo '{"kind":"step","name":"service","state":"ok","text":"","command":""}'
              ;;
            esac

            """
    }

    func stop() async {
        await app.stop()
        UserDefaults.standard.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: folder)
    }

    /// The menu of the host chip, for the workspace of the Local engine.
    func chipMenu() throws -> NSMenu {
        app.work.show(workspaceID: a806bWorkspace, onHost: "rec-local")
        return try #require(app.fullHostChipMenu())
    }

    /// The sheets over the window: card A926, those over the dock's title
    /// bar and dock (design 15's were over `app.shell`).
    var sheets: [AddMachineSheet] {
        dock.rootView.subviews.compactMap { ($0 as? SheetOverlay)?.content as? AddMachineSheet }
    }

    var sheet: AddMachineSheet? { sheets.first }

    /// What the owner does in the sheet: type the name, "Check", "Install".
    func check(_ name: String) async throws {
        let sheet = try #require(sheet)
        sheet.onAction?(.typed(name))
        sheet.onAction?(.check)
        try await a35Until("the check ends") { sheet.model.phase == .checked }
    }

    func install() async throws {
        let sheet = try #require(sheet)
        sheet.onAction?(.install)
        try await a35Until("the install ends") { sheet.model.phase == .installed }
    }
}

@MainActor
private func withA806b(_ bench: A806bBench, _ test: @MainActor (A806bBench) async throws -> Void) async throws {
    do {
        try await test(bench)
    } catch {
        await bench.stop()
        throw error
    }
    await bench.stop()
}

private func a806bPick(_ menu: NSMenu, _ title: String) -> Bool {
    guard let index = menu.items.firstIndex(where: { $0.title == title }) else { return false }
    menu.performActionForItem(at: index)
    return true
}

private func a806bAlive(_ pid: Int32) -> Bool { kill(pid, 0) == 0 }

// MARK: - The tests

@MainActor @Test func a806b_itemOpensTheSheet() async throws {
    let bench = try await A806bBench()
    try await withA806b(bench) { bench in
        let menu = try bench.chipMenu()
        let item = try #require(menu.item(withTitle: "Add a machine…"))
        #expect(item.isEnabled && item.identifier?.rawValue == HostChipMenuID.addMachine)
        #expect(bench.sheet == nil)
        #expect(a806bPick(menu, "Add a machine…"))
        let sheet = try #require(bench.sheet, "the sheet is over the window")
        #expect(sheet.model.phase == .editing)
        #expect(bench.app.addMachineSheetIsOpen && bench.app.moveSheetIsOpen, "the other sheets wait for it")
        // A second pick opens no second sheet: the first one stays (card
        // A935: on the dock `setSheet` replaces, so a count of 1 could not fail).
        #expect(a806bPick(try bench.chipMenu(), "Add a machine…"))
        #expect(bench.sheet === sheet)
        // "Close" takes it away.
        sheet.onAction?(.close)
        #expect(bench.sheet == nil && !bench.app.addMachineSheetIsOpen)
    }
}

@MainActor @Test func a806b_finishedInstallAddsRecordAndConnects() async throws {
    let bench = try await A806bBench()
    try await withA806b(bench) { bench in
        bench.app.openAddMachine()
        try await bench.check("newbox")
        try await bench.install()
        let records = try HostRecordFile(url: bench.hostsFile).load()
        #expect(records.count == 2)
        let added = try #require(records.first { !$0.isLocal })
        #expect(added.name == "newbox" && added.deviceID == a806bDevice)
        #expect(try bench.tokens.token(forHost: added.id) == a806bToken, "the token is in the store")
        #expect(bench.sheet?.model.record == added)
        #expect(bench.sheet?.model.loginHint == "Log in to Claude in a terminal of newbox: run `claude` and follow its login.")
        let app = bench.app
        try await a35Until("the app connects to the new record") {
            app.moveHosts.entries.contains { $0.record.id == added.id && $0.connected }
        }
        #expect(bench.dialed.value.contains(added.id), "the new record connects")
        #expect(bench.app.host.model.hosts.contains { $0.id == added.id })
    }
}

@MainActor @Test func a806b_updateOfKnownMachineKeepsRecord() async throws {
    let url = try #require(URL(string: "ws://100.64.0.9:7433/v1/socket"))
    let known = HostRecord(id: PitwallID.make(), name: "Build box", shortName: "Build", colorHex: "#5b8def", endpoint: .webSocket(url: url), deviceID: a806bDevice)
    let bench = try await A806bBench(known: [known])
    try await withA806b(bench) { bench in
        bench.app.openAddMachine()
        try await bench.check("newbox")
        #expect(bench.sheet?.model.existing?.id == known.id, "the same address is the same machine")
        try await bench.install()
        #expect(try HostRecordFile(url: bench.hostsFile).load().map(\.id) == ["rec-local", known.id], "no second record")
        #expect(bench.sheet?.model.record?.id == known.id)
        // The tool ran `install --update` with no device name.
        #expect(bench.toolLog.value.contains { $0.contains("machine install newbox --update") && !$0.contains("--device-name") })
        // The app connects to the record again (its engine was restarted by the update).
        let app = bench.app
        try await a35Until("the known machine connects again") {
            bench.dialed.value.contains(known.id) && app.moveHosts.entries.contains { $0.record.id == known.id && $0.connected }
        }
        #expect(app.moveHosts.entries.filter { $0.record.id == known.id }.count == 1)
        // `--update` prints no credential: the token is the one that was there.
        #expect(try bench.tokens.token(forHost: known.id) == "old-token")
    }
}

@MainActor @Test func a806b_closedSheetEndsTheTool() async throws {
    let bench = try await A806bBench(script: A806bScript(hang: true))
    try await withA806b(bench) { bench in
        bench.app.openAddMachine()
        try await bench.check("newbox")
        let sheet = try #require(bench.sheet)
        sheet.onAction?(.install)
        try await a35Until("the install runs") { FileManager.default.fileExists(atPath: bench.pidFile.path) && sheet.model.phase == .installing }
        let text = try String(contentsOf: bench.pidFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        let pid = try #require(Int32(text))
        #expect(a806bAlive(pid))
        sheet.onAction?(.close)
        try await a35Until("the process of the tool ends") { !a806bAlive(pid) }
        #expect(bench.sheet == nil)
        #expect(try HostRecordFile(url: bench.hostsFile).load().count == 1, "nothing was added")
    }
}

@MainActor @Test func a806b_quitEndsTheTool() async throws {
    let bench = try await A806bBench(script: A806bScript(hang: true))
    try await withA806b(bench) { bench in
        bench.app.openAddMachine()
        try await bench.check("newbox")
        let sheet = try #require(bench.sheet)
        sheet.onAction?(.install)
        try await a35Until("the install runs") { FileManager.default.fileExists(atPath: bench.pidFile.path) && sheet.model.phase == .installing }
        let text = try String(contentsOf: bench.pidFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        let pid = try #require(Int32(text))
        await bench.app.stop()
        try await a35Until("the process of the tool ends") { !a806bAlive(pid) }
    }
}

@MainActor @Test func a806b_tokenIsInNoLogAndNoPrintedValue() async throws {
    let bench = try await A806bBench()
    try await withA806b(bench) { bench in
        bench.app.openAddMachine()
        try await bench.check("newbox")
        try await bench.install()
        let sheet = try #require(bench.sheet)
        var printed = [String(describing: sheet.model), String(reflecting: sheet.model), bench.app.lastNotice ?? ""]
        printed += bench.toolLog.value
        let file = try String(contentsOf: bench.hostsFile, encoding: .utf8)
        printed.append(file)
        for text in printed {
            #expect(!text.contains(a806bToken))
        }
        #expect(!bench.toolLog.value.isEmpty, "the tool did log its starts and ends")
    }
}

@MainActor @Test func a806b_noRunStartsAfterTheSheetClosedOrTheAppQuit() async throws {
    let bench = try await A806bBench(script: A806bScript(hang: true))
    try await withA806b(bench) { bench in
        let command = MachineCommand.install(sshName: "newbox", update: false, deviceName: "Mac")
        // No sheet: no process.
        for try await _ in bench.app.startMachineRun(command) {}
        #expect(!FileManager.default.fileExists(atPath: bench.pidFile.path))
        // A closed sheet: no process.
        bench.app.openAddMachine()
        bench.sheet?.onAction?(.close)
        for try await _ in bench.app.startMachineRun(command) {}
        #expect(!FileManager.default.fileExists(atPath: bench.pidFile.path))
        // After the quit: no process.
        bench.app.openAddMachine()
        await bench.app.stop()
        for try await _ in bench.app.startMachineRun(command) {}
        #expect(!FileManager.default.fileExists(atPath: bench.pidFile.path))
    }
}
