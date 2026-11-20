import AppKit
import Foundation
import PitwallKit
import Testing
import os

@testable import PitwallMacUI

// Card A926, the builder's test of item 5: the token of "Add a machine"
// reaches only `Pairing.addMachine` (CONTRACTS-8.md 5.2). The app on the
// dock window runs a scripted tool that prints the lines of 4.5 with a
// `credential`, never a real ssh, never the real `pitwall`; after the
// install, no view of the window, no log line and no model of these
// screens holds the token, and the token store does.

private let a926Token = String(repeating: "9d", count: 32)
private let a926Device = "6f1c2d3e-4b5a-4c6d-8e7f-90a1b2c3d4e5"

/// A host in memory: protocol 2, an empty snapshot, `done` for every command.
private actor A926TokenHost {
    private var queue: [Int: [Data?]] = [:]
    private var waiters: [Int: CheckedContinuation<Data?, Never>] = [:]
    private var open: Set<Int> = []
    private var newest = 0

    func accept() -> Int {
        newest += 1
        open.insert(newest)
        return newest
    }

    func next(_ link: Int) async -> Data? {
        if queue[link]?.isEmpty == false { return queue[link]?.removeFirst() ?? nil }
        guard open.contains(link) else { return nil }
        return await withCheckedContinuation { waiters[link] = $0 }
    }

    private func push(_ link: Int, _ frame: Data?) {
        if let waiter = waiters.removeValue(forKey: link) {
            waiter.resume(returning: frame)
        } else {
            queue[link, default: []].append(frame)
        }
    }

    func cut(_ link: Int) {
        guard open.remove(link) != nil else { return }
        push(link, nil)
    }

    func received(_ link: Int, _ frame: Data) throws {
        guard open.contains(link) else { throw TransportError.notConnected("cut") }
        guard case .message(let message)? = try? FrameCodec.decodeFromClient(frame) else { return }
        var reply = PWHostMessage()
        switch message.body {
        case .hello:
            reply.welcome.protocol = 2
            reply.welcome.hostID = "host-\(link)"
            reply.welcome.features = ["terminals", "workspaces", "move"]
        case .ping(let ping):
            reply.pong.nonce = ping.nonce
        case .subscribe(let subscribe):
            guard subscribe.stream == "host" else { return }
            reply.resumeReset.handle = subscribe.handle
            reply.resumeReset.reason = .snapshotOnly
            reply.resumeReset.host.snapshot = PWHostSnapshot()
        case .command(let command):
            reply.commandResult.commandID = command.commandID
            reply.commandResult.result = .done(PWDone())
        default:
            return
        }
        if let frame = try? FrameCodec.encode(reply) { push(link, frame) }
    }
}

private struct A926TokenDialer: TransportDialer {
    let host: A926TokenHost
    func dial() async throws -> any Transport { A926TokenTransport(host: host, link: await host.accept()) }
}

private struct A926TokenTransport: Transport {
    let host: A926TokenHost
    let link: Int
    func send(_ frame: Data) async throws { try await host.received(link, frame) }
    func receive() async throws -> Data? { await host.next(link) }
    func close() async { await host.cut(link) }
}

/// A token store in memory that keeps what it was given.
private final class A926TokenStore: TokenStore, Sendable {
    private let stored = OSAllocatedUnfairLock(initialState: [String: String]())
    func token(forHost hostID: String) throws -> String? { stored.withLock { $0[hostID] } }
    func setToken(_ token: String?, forHost hostID: String) throws { stored.withLock { $0[hostID] = token } }
}

@MainActor
private final class A926TokenPoster: NotificationPoster {
    var onOpen: (@MainActor (_ chatID: String, _ workspaceID: String) -> Void)?
    func requestPermission() {}
    func post(id: String, notification: ChatNotification) {}
}

/// The tool, as a script that prints the lines of 4.5: a probe that is
/// ready, then an install with the `credential` line and its token.
private func a926Script() -> String {
    let check = #"{"kind":"check","name":"git","ok":false,"required":true,"value":"","text":"git 2.30 or later is needed on newbox.","command":"sudo apt install git"}"#
    let end = #"{"kind":"end","ready":true,"os":"linux","arch":"arm64","host_name":"newbox","address":"100.64.0.9","engine":""}"#
    let credential =
        "{\"kind\":\"credential\",\"name\":\"newbox\",\"url\":\"ws://100.64.0.9:7433/v1/socket\",\"device_id\":\"\(a926Device)\",\"token\":\"\(a926Token)\"}"
    return """
        #!/bin/bash
        echo "tool: $*" >&2
        case "$2" in
        probe)
          echo '\(check)'
          echo '\(end)'
          ;;
        install)
          echo '{"kind":"step","name":"root","state":"ok","text":"","command":""}'
          echo '\(credential)'
          echo '{"kind":"step","name":"credential","state":"ok","text":"","command":""}'
          ;;
        esac

        """
}

/// Every text that a view under `root` holds: what it shows, its tooltip,
/// its placeholder, and what it gives VoiceOver.
@MainActor
private func a926Texts(_ root: NSView) -> [String] {
    var texts = [root.toolTip ?? "", root.accessibilityLabel() ?? "", root.accessibilityHelp() ?? "", root.accessibilityTitle() ?? ""]
    if let value = root.accessibilityValue() { texts.append("\(value)") }
    switch root {
    case let field as NSTextField:
        texts += [field.stringValue, field.attributedStringValue.string, field.placeholderString ?? "", field.placeholderAttributedString?.string ?? ""]
    case let button as NSButton:
        texts += [button.title, button.attributedTitle.string, button.menu.map { $0.items.map(\.title).joined() } ?? ""]
    case let text as NSTextView:
        texts.append(text.string)
    default:
        break
    }
    return texts + root.subviews.flatMap(a926Texts)
}

/// Waits for `done`, as `a35Until` does, but up to two minutes: the tool is
/// a process, and its lines reach the sheet through the main actor, which
/// the whole suite shares (in a run of the whole MacApp suite, waits of 30
/// seconds ran out here while the main actor was busy for others).
@MainActor
private func a926Until(_ what: String, _ done: @MainActor () async -> Bool) async throws {
    try await waitUntil(what, seconds: 120, done)
}

@MainActor @Test func a926_theTokenOfAddAMachineIsInNoViewNoLogLineAndNoModel() async throws {
    let folder = URL(fileURLWithPath: "/tmp/pw-a926t-\(UUID().uuidString.prefix(8))")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let suite = "pitwall.test.a926.token.\(UUID().uuidString)"
    defer {
        UserDefaults.standard.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: folder)
    }
    let hostsFile = folder.appendingPathComponent("hosts.json")
    let tokens = A926TokenStore()
    let dock = dockHost()
    let app = AppModel(
        config: AppConfig(
            enginePath: folder.appendingPathComponent("pitwalld"), toolPath: folder.appendingPathComponent("pitwall"), hostsFile: hostsFile,
            localRoot: folder),
        tokens: tokens, defaults: try #require(UserDefaults(suiteName: suite)), dock: dock)
    app.notifier = Notifier(bundleIdentifier: nil, makePoster: { A926TokenPoster() })
    app.appIsActive = { false }
    dock.controller.paletteActions = AppWindow.paletteActions(of: app)
    let program = folder.appendingPathComponent("fake-pitwall")
    try a926Script().write(to: program, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
    let log = Shared<[String]>([])
    app.machineTool = MachineTool(program: program, log: { line in log.change { $0.append(line) } })
    let host = A926TokenHost()
    app.dialer = { _ in A926TokenDialer(host: host) }

    do {
        // "Add a machine…" from the command bar, as the owner picks it.
        dock.controller.openPalette(">", animated: false)
        let add = try #require(dock.controller.palette.items.first { $0.label == "Machines: Add a machine…" })
        add.run()
        let sheet = try #require((dock.shownSheet as? SheetOverlay)?.content as? AddMachineSheet)
        sheet.onAction?(.typed("newbox"))
        sheet.onAction?(.check)
        try await a926Until("the check ends") { sheet.model.phase == .checked }
        sheet.onAction?(.install)
        try await a926Until("the install ends") { sheet.model.phase == .installed }
        let added = try #require(try HostRecordFile(url: hostsFile).load().first)
        try await a926Until("the app connects to the new machine") { app.moveHosts.entries.contains { $0.record.id == added.id && $0.connected } }
        dock.rootView.layoutSubtreeIfNeeded()

        // The token is where it belongs, and only there.
        #expect(try tokens.token(forHost: added.id) == a926Token)
        var held = a926Texts(dock.rootView) + (dock.window?.contentView.map(a926Texts) ?? [])
        held += [String(reflecting: sheet.model), String(describing: sheet.model), String(reflecting: app.moveHosts), String(reflecting: app.moves.sheet)]
        held += [String(reflecting: app.host.model), app.lastNotice ?? "", try String(contentsOf: hostsFile, encoding: .utf8)]
        held += log.value
        #expect(!log.value.isEmpty, "the tool logged its start and end")
        #expect(held.contains { $0.contains("Log in to Claude in a terminal of newbox") }, "the views were read")
        for text in held where text.contains(a926Token) {
            Issue.record("the token is in: \(text.prefix(80))")
        }
    } catch {
        await app.stop()
        throw error
    }
    await app.stop()
}

// MARK: - Card A935: what the test above does not reach

// The check of A926 (item 2 of card A935): the test above would miss the
// token in a line of the controller's own `os.Logger`, on a pasteboard, and
// on the two paths where the install fails with a credential in hand: a
// credential for another address, and a token store that fails. Each test
// below runs the controller of "Add a machine" with its sheet and a tool
// that gives the lines of 4.5, presses every "Copy" the sheet shows, and
// then finds the token nowhere but where it belongs.

private let a935Address = "100.64.0.9"

/// The tool: a probe that is ready with a failing check that has a command
/// to copy, and an install whose credential names `address`.
@MainActor
private func a935Tool(credentialAddress address: String) -> AddMachineController.Run {
    let check = #"{"kind":"check","name":"git","ok":false,"required":true,"value":"","text":"git 2.30 or later is needed on newbox.","command":"sudo apt install git"}"#
    let end = #"{"kind":"end","ready":true,"os":"linux","arch":"arm64","host_name":"newbox","address":"100.64.0.9","engine":""}"#
    let credential =
        "{\"kind\":\"credential\",\"name\":\"newbox\",\"url\":\"ws://\(address):7433/v1/socket\",\"device_id\":\"\(a926Device)\",\"token\":\"\(a926Token)\"}"
    let install = [
        #"{"kind":"step","name":"root","state":"ok","text":"","command":""}"#, credential,
        #"{"kind":"step","name":"credential","state":"ok","text":"","command":""}"#,
    ]
    return { command in
        let lines: [String]
        switch command {
        case .probe: lines = [check, end]
        case .install: lines = install
        case .remove: lines = []
        }
        return AsyncThrowingStream { continuation in
            for line in lines.compactMap(MachineLines.parse) { continuation.yield(line) }
            continuation.finish()
        }
    }
}

/// A token store in memory that keeps every token it was given, or, with
/// `fails`, refuses each one (a keychain that is locked).
private final class A935Tokens: TokenStore, Sendable {
    struct Refused: Error {}
    private let fails: Bool
    private let stored = OSAllocatedUnfairLock(initialState: [String: String]())

    init(fails: Bool = false) { self.fails = fails }

    var all: [String: String] { stored.withLock { $0 } }
    func token(forHost hostID: String) throws -> String? { stored.withLock { $0[hostID] } }

    func setToken(_ token: String?, forHost hostID: String) throws {
        if fails { throw Refused() }
        stored.withLock { $0[hostID] = token }
    }
}

/// Card A945. The lines of the log of this process from the subsystem of
/// the app, at every level, `.debug` included, while the tap runs: `log
/// stream` in a child process (the log store of the process keeps no
/// `.debug` line). Its output is read on the queue of its pipe and waited
/// for in a detached task: the main actor answers meanwhile (A935 read the
/// store inside a wait on the main actor, 1.5 seconds alone, over 6 under
/// load).
///
/// Card A945b: the stream ends by itself after 5 minutes (a test process
/// that is killed leaves none behind); at its end the pipe's handler lets
/// go (at the end of a file it is called again and again with no data: one
/// core per tap); a stream that ended or could not run fails at once with
/// what it wrote; a stream that dropped lines fails.
///
/// Card A945d: the stream is in the compact style. The styles `ndjson` and
/// `json` drop lines under a flood and say nothing; the compact one says so
/// on its own line (`droppedBanner`), which fails the tap.
private final class A935LogTap: Sendable {
    /// What a stream in the compact style prints when it dropped lines.
    static let droppedBanner = "=== Messages dropped during live streaming"

    /// The stream dropped lines: one of them could hold the token.
    struct Dropped: Error {
        let line: String
    }

    private let process = Process()
    private let out = Pipe()
    private let err = Pipe()
    private let output = OSAllocatedUnfairLock(initialState: "")
    private let onMain = OSAllocatedUnfairLock(initialState: false)
    private let calls = OSAllocatedUnfairLock(initialState: 0)
    /// The handler read the end of the stream.
    private let ended = OSAllocatedUnfairLock(initialState: false)

    init() throws {
        let pid = ProcessInfo.processInfo.processIdentifier
        process.executableURL = URL(fileURLWithPath: "/usr/bin/log")
        process.arguments = [
            "stream", "--timeout", "30m", "--level", "debug", "--style", "compact", "--predicate",
            "processIdentifier == \(pid) AND subsystem == \"pitwall\"",
        ]
        process.standardOutput = out
        process.standardError = err
        out.fileHandleForReading.readabilityHandler = { [output, onMain, calls, ended] handle in
            calls.withLock { $0 += 1 }
            if Thread.isMainThread { onMain.withLock { $0 = true } }
            let data = handle.availableData
            // The end of the stream: no more calls.
            guard !data.isEmpty else {
                handle.readabilityHandler = nil
                ended.withLock { $0 = true }
                return
            }
            output.withLock { $0 += String(decoding: data, as: UTF8.self) }
        }
        try process.run()
    }

    deinit {
        out.fileHandleForReading.readabilityHandler = nil
        if process.isRunning { process.terminate() }
        try? out.fileHandleForReading.close()
        try? err.fileHandleForReading.close()
    }

    /// True when a part of the read ran on the main thread.
    var readOnMain: Bool { onMain.withLock { $0 } }
    /// How many times the pipe's handler was called.
    var handlerCalls: Int { calls.withLock { $0 } }
    /// The `log stream` of the tap still runs.
    var isRunning: Bool { process.isRunning }

    /// Why the tap could not read the log: the test records it in its own task, so the issue is the test's
    /// (an issue recorded in a detached task belongs to no test).
    struct Failure: Error, CustomStringConvertible {
        let description: String
    }

    /// Returns once the stream runs: a line of the test's own came through.
    func start() async throws {
        do {
            try await Task.detached { try await self.waitFor("a935 start of the run \(UUID().uuidString)") }.value
        } catch let failure as Failure {
            Issue.record(Comment(rawValue: failure.description))
            throw failure
        }
    }

    /// The messages of the run. A line of the test's own comes last: once
    /// the stream has it, it has every line before it. The stream is ended,
    /// and its output read to its end (card A945d: a notice of dropped
    /// lines can come last) before its pipes are let go.
    func finish() async throws -> [String] {
        let end: (running: Bool, ended: Bool, output: String)
        do {
            end = try await Task.detached {
                try await self.waitFor("a935 end of the run \(UUID().uuidString)")
                self.process.terminate()
                let deadline = ContinuousClock.now + .seconds(30)
                while self.process.isRunning || !self.ended.withLock({ $0 }), ContinuousClock.now < deadline {
                    try await Task.sleep(for: .milliseconds(10))
                }
                self.out.fileHandleForReading.readabilityHandler = nil
                try? self.out.fileHandleForReading.close()
                try? self.err.fileHandleForReading.close()
                return (self.process.isRunning, self.ended.withLock { $0 }, self.output.withLock { $0 })
            }.value
        } catch let failure as Failure {
            Issue.record(Comment(rawValue: failure.description))
            throw failure
        }
        #expect(!end.running, "the log stream ended")
        #expect(end.ended, "its output was read to its end")
        do {
            return try Self.messages(in: end.output)
        } catch let dropped as Dropped {
            Issue.record(Comment(rawValue: "the log stream dropped lines: \(dropped.line)"))
            throw dropped
        }
    }

    private func waitFor(_ marker: String) async throws {
        let log = Logger(subsystem: "pitwall", category: "a935")
        let deadline = ContinuousClock.now + .seconds(120)
        while true {
            if pthread_main_np() != 0 { onMain.withLock { $0 = true } }
            if output.withLock({ $0.contains(marker) }) { return }
            guard process.isRunning else {
                let said = String(decoding: (try? err.fileHandleForReading.readToEnd()) ?? Data(), as: UTF8.self)
                throw Failure(description: "the log stream ended (status \(process.terminationStatus)) before \(marker): \(said)")
            }
            guard ContinuousClock.now < deadline else {
                throw Failure(description: "the log stream did not show \(marker) in 120 seconds")
            }
            // Again until the stream shows it: it may not have begun yet.
            log.error("\(marker, privacy: .public)")
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    /// The message of each line of a stream in the compact style: the text
    /// after `[pitwall:<category>] `; a line that is not one (the stream's
    /// head), as it is. The notice of dropped lines throws `Dropped`.
    /// Only a line that starts with a time ("2026-11-20 03:43:27.922 ") is an entry: the rest of a message
    /// written on more lines comes as it is, even when it holds "[pitwall:x] " (card A945d).
    static func messages(in output: String) throws -> [String] {
        try output.split(separator: "\n").map { line in
            if line.hasPrefix(droppedBanner) { throw Dropped(line: String(line)) }
            guard line.prefixMatch(of: #/\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}\.\d+ /#) != nil, let tag = line.range(of: "[pitwall:"),
                let end = line[tag.upperBound...].range(of: "] ")
            else { return String(line) }
            return String(line[end.upperBound...])
        }
    }

    /// What the stream wrote, as it wrote it: the token search reads it too, so it does not hang on the parse.
    var raw: String { output.withLock { $0 } }
}

/// What one run of "Add a machine" left: every text that could hold the
/// token, the records of the hosts file, the error of the sheet, and the
/// lines of the log of the app.
private struct A935Run {
    var held: [String]
    var records: [HostRecord]
    var error: String
    var log: [String]
}

/// Runs "Add a machine" from the name to the end of the install (`ends`),
/// with `tokens` and a credential that names `credentialAddress`, pressing
/// every "Copy" the sheet shows after the check and after the install.
/// `held`: the sheet's views, the model, what "Copy" copied and the
/// pasteboard it wrote, the general pasteboard (only read, never written),
/// the log of the app, and the hosts file.
@MainActor
private func a935AddMachine(_ name: String, tokens: any TokenStore, credentialAddress: String, ends: AddMachineModel.Phase) async throws -> A935Run {
    let folder = URL(fileURLWithPath: "/tmp/pw-a935-\(name)-\(UUID().uuidString.prefix(8))")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let hostsFile = folder.appendingPathComponent("hosts.json")
    let tap = try A935LogTap()
    try await tap.start()
    let controller = AddMachineController(
        hostsFile: hostsFile, tokens: tokens, deviceName: "Marc's MacBook", run: a935Tool(credentialAddress: credentialAddress))
    let sheet = AddMachineSheet(model: controller.model)
    sheet.frame = NSRect(origin: .zero, size: AddMachineSheet.size)
    sheet.onAction = { controller.send($0) }
    controller.changed = { sheet.model = controller.model }
    let board = testPasteboard("a935.\(name)")
    var copies: [String] = []
    controller.copy = { text in
        copies.append(text)
        board.clearContents()
        board.setString(text, forType: .string)
    }
    // Each "Copy" that the sheet shows now: a check's, a failed step's.
    func copyAll() {
        sheet.layoutSubtreeIfNeeded()
        for id in controller.model.rows.map(\.id) + controller.model.steps.map(\.name) { _ = press(sheet, AddMachineID.copy(id)) }
    }

    sheet.onAction?(.typed("newbox"))
    sheet.onAction?(.check)
    try await a926Until("the check ends") { controller.model.phase == .checked }
    copyAll()
    sheet.onAction?(.install)
    try await a926Until("the install ends") { controller.model.phase == ends }
    copyAll()
    #expect(copies.contains("sudo apt install git"), "the sheet's Copy was pressed")

    var held = a926Texts(sheet) + [String(reflecting: controller.model), String(describing: controller.model)]
    held += copies + [board.string(forType: .string) ?? "", NSPasteboard.general.string(forType: .string) ?? ""]
    let log = try await tap.finish()
    #expect(log.contains { $0.hasPrefix("a935 end of the run") }, "the log was read")
    #expect(!tap.readOnMain, "the log was read off the main actor")
    held += log + [tap.raw]
    held.append((try? String(contentsOf: hostsFile, encoding: .utf8)) ?? "")
    let records = (try? HostRecordFile(url: hostsFile).load()) ?? []
    return A935Run(held: held, records: records, error: controller.model.error, log: log)
}

private func a935ExpectNoToken(in held: [String]) {
    for text in held where text.contains(a926Token) {
        Issue.record("the token is in: \(text.prefix(80))")
    }
}

@MainActor @Test func a935_theTokenIsInNoLogLineAndOnNoPasteboard() async throws {
    let tokens = A935Tokens()
    let run = try await a935AddMachine("added", tokens: tokens, credentialAddress: a935Address, ends: .installed)
    // The token is in the token store, for the new record, and nowhere else.
    let record = try #require(run.records.first)
    #expect(tokens.all == [record.id: a926Token])
    a935ExpectNoToken(in: run.held)
}

@MainActor @Test func a935_aCredentialForAnotherAddressLeavesTheTokenNowhere() async throws {
    let tokens = A935Tokens()
    let run = try await a935AddMachine("elsewhere", tokens: tokens, credentialAddress: "100.64.0.10", ends: .failed)
    #expect(run.error == "The machine gave a credential for another address. Nothing was changed.")
    #expect(run.log.contains("a credential named another address than the probe"), "the controller's own log was read")
    #expect(run.records.isEmpty && tokens.all.isEmpty, "nothing was changed")
    a935ExpectNoToken(in: run.held)
}

@MainActor @Test func a935_aTokenStoreThatFailsLeavesTheTokenNowhere() async throws {
    let run = try await a935AddMachine("refused", tokens: A935Tokens(fails: true), credentialAddress: a935Address, ends: .failed)
    #expect(run.error == "The machine was installed, but Pitwall could not save its record. Install again to retry.")
    #expect(run.log.contains { $0.hasPrefix("the install stopped: ") }, "the controller's own log was read")
    #expect(run.records.isEmpty, "no record without its token")
    a935ExpectNoToken(in: run.held)
}

// MARK: - Card A945: the log is read off the main actor, `.debug` included

@MainActor @Test func a945_theLogIsReadOffTheMainActorAndADebugLineIsCaught() async throws {
    let tap = try A935LogTap()
    // The main actor answers while the log is read: a task on it goes on ticking.
    let ticks = Shared(0)
    let ticker = Task { @MainActor in
        while !Task.isCancelled {
            ticks.change { $0 += 1 }
            try? await Task.sleep(for: .milliseconds(5))
        }
    }
    defer { ticker.cancel() }
    try await tap.start()
    let before = ticks.value
    // A `.debug` line with a `.public` value: the store of the process has no such line; the stream has it.
    let secret = "a945-debug-\(UUID().uuidString)"
    Logger(subsystem: "pitwall", category: "add-machine").debug("leak \(secret, privacy: .public)")
    let log = try await tap.finish()
    #expect(log.contains("leak \(secret)"), "a .debug .public line is caught")
    #expect(!tap.readOnMain, "no part of the read ran on the main thread")
    #expect(ticks.value > before, "the main actor answered while the log was read")
}

// MARK: - Card A945b: a tap that finished costs nothing

@MainActor @Test func a945b_aFinishedTapCallsNothingAndLeavesNoStream() async throws {
    let tap = try A935LogTap()
    try await tap.start()
    _ = try await tap.finish()
    #expect(!tap.isRunning, "no log stream is left")
    // The pipe's handler is not called again: before card A945b it was
    // called with no data without end, about one core for each tap.
    try await Task.sleep(for: .milliseconds(100))
    let after = tap.handlerCalls
    try await Task.sleep(for: .milliseconds(500))
    #expect(tap.handlerCalls == after, "\(tap.handlerCalls - after) calls after the end")
}

// MARK: - Card A945d: a stream that dropped lines fails

@MainActor @Test func a945d_aStreamThatDroppedLinesFailsAndEachMessageIsItsText() throws {
    // A stream in the compact style, as `log stream` prints it: its head, two lines of the app.
    let head = "Filtering the log data using \"processIdentifier == 1 AND subsystem == \"pitwall\"\"\nTimestamp               Ty Process[PID:TID]\n"
    let lines =
        "2026-11-20 03:43:27.922 E  MacAppPackageTests[1:a8bab38] [pitwall:add-machine] a credential named another address than the probe\n"
        + "2026-11-20 03:43:27.923 Df MacAppPackageTests[1:a8bab38] [pitwall:a935] a935 end of the run 7\n"
    let messages = try A935LogTap.messages(in: head + lines)
    #expect(Array(messages.suffix(2)) == ["a credential named another address than the probe", "a935 end of the run 7"])
    // The second line of a message that holds "[pitwall:x] " comes whole.
    let more = try A935LogTap.messages(in: head + lines + "and its next line, which names [pitwall:a935] 9d9d\n")
    #expect(more.last == "and its next line, which names [pitwall:a935] 9d9d")
    // The same stream after it dropped lines under a flood (its words, as `log stream` prints them): it fails.
    let dropped = head + lines + "=== Messages dropped during live streaming (use `log show` to see what they were)\n"
    #expect(throws: A935LogTap.Dropped.self) { try A935LogTap.messages(in: dropped) }
}
