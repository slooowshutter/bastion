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
    let deadline = ContinuousClock.now + .seconds(120)
    while !(await done()) {
        guard ContinuousClock.now < deadline else {
            Issue.record("not in 120 seconds: \(what)")
            throw CancellationError()
        }
        try await Task.sleep(for: .milliseconds(5))
    }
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
