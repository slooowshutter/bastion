import AppKit
import Foundation
import BastionKit
import Testing

@testable import BastionMacUI

// Card A725. A host newer than this app (CONTRACTS-7.md 2.6): both speak
// protocol 2 and connect, and the host sends a `HostEvent` arm that this
// build does not know. The window of that host shows the banner under its
// title bar; its close button takes it away. A host in memory, as in A977.

/// A `HostEvent` arm that no build of this schema has: field 40, wire type
/// 2 (the tag 322 as a varint), empty.
private let a725NewArm = Data([0xC2, 0x02, 0x00])

/// A host in memory that welcomes, sends its snapshot, then one event of a
/// newer schema.
private actor A725Host {
    private var queue: [Data?] = []
    private var waiter: CheckedContinuation<Data?, Never>?
    private var open = false

    /// A new connection: what the last one left is gone.
    func dialed() {
        queue = []
        open = true
    }

    func next() async -> Data? {
        if !queue.isEmpty { return queue.removeFirst() }
        guard open else { return nil }
        return await withCheckedContinuation { waiter = $0 }
    }

    /// The app closed the connection: its read ends.
    func cut() {
        open = false
        waiter?.resume(returning: nil)
        waiter = nil
    }

    private func push(_ message: BNHostMessage) {
        guard let frame = try? FrameCodec.encode(message) else { return }
        if let waiter {
            self.waiter = nil
            waiter.resume(returning: frame)
        } else {
            queue.append(frame)
        }
    }

    func received(_ frame: Data) throws {
        guard case .message(let message)? = try? FrameCodec.decodeFromClient(frame) else { return }
        var reply = BNHostMessage()
        switch message.body {
        case .hello:
            reply.welcome.protocol = 2
            reply.welcome.hostID = "host-studio"
            reply.welcome.build = "newer"
            reply.welcome.os = "macos"
            reply.welcome.features = ["terminals", "workspaces"]
        case .ping(let ping):
            reply.pong.nonce = ping.nonce
        case .subscribe(let subscribe):
            guard subscribe.stream == "host" else { return }
            reply.resumeReset.handle = subscribe.handle
            reply.resumeReset.reason = .snapshotOnly
            reply.resumeReset.host.snapshot = BNHostSnapshot()
            push(reply)
            var event = BNHostEvent()
            event.handle = subscribe.handle
            event.seq = 1
            event = try BNHostEvent(serializedBytes: try event.serializedData() + a725NewArm)
            reply = BNHostMessage.with { $0.hostEvent = event }
        case .command(let command):
            reply.commandResult.commandID = command.commandID
            reply.commandResult.result = .done(BNDone())
        default:
            return
        }
        push(reply)
    }
}

private struct A725Dialer: TransportDialer {
    let host: A725Host
    func dial() async throws -> any Transport {
        await host.dialed()
        return A725Transport(host: host)
    }
}

private struct A725Transport: Transport {
    let host: A725Host
    func send(_ frame: Data) async throws { try await host.received(frame) }
    func receive() async throws -> Data? { await host.next() }
    func close() async { await host.cut() }
}

private final class A725Tokens: TokenStore, @unchecked Sendable {
    func token(forHost hostID: String) throws -> String? { "a725-token" }
    func setToken(_ token: String?, forHost hostID: String) throws {}
}

@MainActor
private final class A725QuietPoster: NotificationPoster {
    var onOpen: (@MainActor (_ chatID: String, _ workspaceID: String) -> Void)?
    func requestPermission() {}
    func post(id: String, notification: ChatNotification) {}
}

@MainActor
@Test func a725_aNewerHostShowsItsBannerUntilClosed() async throws {
    let root = URL(fileURLWithPath: "/tmp/pw-a725-\(UUID().uuidString.prefix(8))")
    let suite = "bastion.test.a725.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer {
        UserDefaults.standard.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }
    let dock = dockHost()
    let app = AppModel(
        config: AppConfig(
            enginePath: root.appendingPathComponent("bastiond"), toolPath: root.appendingPathComponent("bastion"),
            hostsFile: root.appendingPathComponent("hosts.json"), localRoot: root),
        tokens: A725Tokens(), defaults: defaults, dock: dock)
    app.notifier = Notifier(bundleIdentifier: nil, makePoster: { A725QuietPoster() })
    app.appIsActive = { false }
    let host = A725Host()
    app.makeConnection = { record in
        Connection(
            dialer: A725Dialer(host: host), credentials: Credentials(deviceID: record.deviceID, token: "a725-token", build: "test"),
            timing: ConnectionTiming(pingInterval: 30, handshakeTimeout: 5, probeTimeout: 0.2, reconnectDelays: [0, 0.5, 1, 2]))
    }
    let words = "Bastion on Studio Mac is newer than this app. Update Bastion on this Mac to see everything."
    #expect(AppModel.newerText("Studio\u{200B} Mac") == words, "the name rule of 2.5")

    try await app.addHost(
        HostRecord(
            id: "rec-studio", name: "Studio Mac", shortName: "Stud", colorHex: "#f59e0b",
            endpoint: .webSocket(url: try #require(URL(string: "ws://100.64.0.9:7433/v1/socket"))), deviceID: "device-a725"))
    try await waitUntil("the banner of Studio Mac shows", seconds: 60) { dock.newerHostText == words }

    // It blocks nothing: the dock sits under it.
    let content = try #require(dock.window?.contentView)
    content.frame.size = Theme.Metric.referenceSize
    content.layoutSubtreeIfNeeded()
    let banner = try #require(find(content, DockNewerHostView.id))
    let panes = try #require(content.subviews.first { $0 is DockView })
    #expect(banner.frame.minY == DockMetrics.titleBar && banner.frame.height == DockNewerHostView.height)
    #expect(panes.frame.minY == banner.frame.maxY)
    try Snapshotter.png(of: content, size: Theme.Metric.referenceSize).write(to: shotsDir.appendingPathComponent("a725-banner.png"))

    // Closed: gone, and the dock goes up again.
    let close = try #require(find(content, DockNewerHostClose.id))
    #expect(close.accessibilityPerformPress())
    #expect(dock.newerHostText == nil)
    content.layoutSubtreeIfNeeded()
    #expect(panes.frame.minY == DockMetrics.titleBar)
    await app.stop()
}

@MainActor
@Test func a725_anApprovalWithAnUnknownOptionSaysSo() throws {
    func card(newer: Bool) -> (ApprovalRow, NSView) {
        let summary = ApprovalSummary(title: "Run a command", box: "make deploy", boxIsCommand: true, needsNewerApp: newer)
        let row = ApprovalRow(id: "approval-q1", gapAbove: .none, requestID: "q1", itemID: "i1", summary: summary, isFirst: true)
        return (row, ChatBlockViews.makeView(for: .approval(row), width: 700, expanded: [], host: nil) { _ in })
    }
    let (plainRow, plain) = card(newer: false)
    let (newerRow, newer) = card(newer: true)
    #expect(find(plain, ChatBlockID.approvalNewerNote("q1")) == nil)
    let note = try #require(find(newer, ChatBlockID.approvalNewerNote("q1")) as? NSTextField)
    #expect(note.stringValue == "This request needs a newer Bastion. Update Bastion on this Mac to answer it.")
    #expect(find(newer, ChatBlockID.allow("q1")) != nil && find(newer, ChatBlockID.deny("q1")) != nil, "the buttons it knows still answer")
    let grows = Theme.Chat.approvalNoteTop + Theme.Chat.approvalNoteHeight
    #expect(ChatBlockViews.height(for: .approval(newerRow), width: 700, expanded: []) == ChatBlockViews.height(for: .approval(plainRow), width: 700, expanded: []) + grows)
    #expect(newer.frame.height == plain.frame.height + grows)
}
