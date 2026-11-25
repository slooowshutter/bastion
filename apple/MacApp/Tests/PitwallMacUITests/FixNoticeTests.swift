import AppKit
import Foundation
import PitwallKit
import Testing

@testable import PitwallMacUI

// Fix wave "mac", item 1 (25 Nov 2026). A terminal that ⌘T or "+" could not
// open, and every notice of the app, reached only the log: the owner saw
// nothing. Now they show as the toast of a problem at the foot of the window.

/// A host in memory that welcomes the app, sends an empty snapshot, and
/// refuses every command with the same error.
private actor RefusingHost {
    private var queue: [Data?] = []
    private var waiter: CheckedContinuation<Data?, Never>?

    func next() async -> Data? {
        if !queue.isEmpty { return queue.removeFirst() }
        return await withCheckedContinuation { waiter = $0 }
    }

    private func push(_ frame: Data?) {
        if let waiter {
            self.waiter = nil
            waiter.resume(returning: frame)
        } else {
            queue.append(frame)
        }
    }

    func cut() { push(nil) }

    func received(_ frame: Data) {
        guard case .message(let message)? = try? FrameCodec.decodeFromClient(frame) else { return }
        var reply = PWHostMessage()
        switch message.body {
        case .hello:
            reply.welcome.protocol = 2
            reply.welcome.hostID = "host-box"
            reply.welcome.features = ["terminals", "workspaces"]
        case .ping(let ping):
            reply.pong.nonce = ping.nonce
        case .subscribe(let subscribe):
            guard subscribe.stream == "host" else { return }
            reply.resumeReset.handle = subscribe.handle
            reply.resumeReset.reason = .snapshotOnly
            reply.resumeReset.host.snapshot = PWHostSnapshot()
        case .command(let command):
            reply.commandResult.commandID = command.commandID
            reply.commandResult.result = a35Error(.failedPrecondition, "no shell on this machine")
        default:
            return
        }
        if let frame = try? FrameCodec.encode(reply) { push(frame) }
    }
}

private struct RefusingDialer: TransportDialer {
    let host: RefusingHost
    func dial() async throws -> any Transport { RefusingTransport(host: host) }
}

private struct RefusingTransport: Transport {
    let host: RefusingHost
    func send(_ frame: Data) async throws { await host.received(frame) }
    func receive() async throws -> Data? { await host.next() }
    func close() async { await host.cut() }
}

private struct FixTokens: TokenStore {
    func token(forHost hostID: String) throws -> String? { "token" }
    func setToken(_ token: String?, forHost hostID: String) throws {}
}

/// The app with one machine, "Box", that refuses every command.
@MainActor
private func withRefusingBox(_ test: @MainActor (AppModel, DockAppHost) async throws -> Void) async throws {
    let suite = "pitwall.test.fixnotice.\(UUID().uuidString)"
    let root = URL(fileURLWithPath: "/tmp/pw-fix-\(UUID().uuidString.prefix(8))")
    let dock = dockHost()
    let app = AppModel(
        config: AppConfig(
            enginePath: root.appendingPathComponent("pitwalld"), toolPath: root.appendingPathComponent("pitwall"),
            hostsFile: root.appendingPathComponent("hosts.json"), localRoot: root),
        tokens: FixTokens(), defaults: try #require(UserDefaults(suiteName: suite)), dock: dock)
    app.appIsActive = { false }
    let host = RefusingHost()
    app.dialer = { _ in RefusingDialer(host: host) }
    let record = HostRecord(
        id: "rec-box", name: "Box", shortName: "box", colorHex: "#5b8def",
        endpoint: .webSocket(url: try #require(URL(string: "ws://100.64.0.7:7433/v1/socket"))), deviceID: "device-mac")
    try await app.addHost(record)
    try await a35Until("Box is connected") { app.chat.isReady("rec-box") }
    do {
        try await test(app, dock)
    } catch {
        await app.stop()
        throw error
    }
    await app.stop()
    UserDefaults.standard.removePersistentDomain(forName: suite)
    try? FileManager.default.removeItem(at: root)
}

@MainActor
private func shownToast(_ dock: DockAppHost) -> PaletteToastView? {
    dock.controller.root.subviews.compactMap { $0 as? PaletteToastView }.last
}

@MainActor @Test func fix_newTerminalThatTheHostRefusesShowsAProblemToast() async throws {
    try await withRefusingBox { app, dock in
        // ⌘T with one machine and no workspace: a terminal there.
        app.addTab()
        try await a35Until("the toast of the refusal") { shownToast(dock)?.text == "Box did not open a terminal: no shell on this machine" }
        #expect(shownToast(dock)?.isProblem == true)
        #expect(app.lastNotice == "Box did not open a terminal: no shell on this machine")
    }
}

@MainActor @Test func fix_plusOnAMachineThatIsGoneShowsAProblemToast() async throws {
    try await withRefusingBox { app, dock in
        let plus = try #require(dock.plusSource)
        plus.newTerminal("rec-gone")
        try await a35Until("the toast of the machine that is gone") { shownToast(dock)?.text.contains("did not open a terminal") == true }
        let text = try #require(shownToast(dock)?.text)
        #expect(text == "The machine did not open a terminal: it is not one of the machines of this app", "\(text)")
        #expect(shownToast(dock)?.isProblem == true)
    }
}

@MainActor @Test func fix_aProblemToastHasTheAlertSignAndStaysLonger() throws {
    let dock = dockHost()
    dock.controller.palette.say("Home Mac did not open a terminal: no such folder", isProblem: true)
    let toast = try #require(shownToast(dock))
    #expect(toast.isProblem && toast.text == "Home Mac did not open a terminal: no such folder")
    #expect(Theme.Bar.problemTime > Theme.Bar.toastTime)
    dock.controller.palette.say("Theme: Line under tabs, Off")
    let confirmation = try #require(shownToast(dock))
    #expect(!confirmation.isProblem && dock.controller.palette.shownToast == "Theme: Line under tabs, Off")

    // On the sample window, for the review: the toast of a problem at the foot, over the status bar.
    let window = try Fixture.dockWindow(style: StyleModel(defaults: MemoryDefaults()))
    let root = window.root
    root.setFrameSize(Theme.Metric.referenceSize)
    root.layoutSubtreeIfNeeded()
    window.palette.say("Home Mac did not open a terminal: no such folder /Users/marc/code/fitfight", isProblem: true)
    let placed = try #require(root.subviews.compactMap { $0 as? PaletteToastView }.last)
    #expect(placed.frame.width > 0 && root.bounds.contains(placed.frame.insetBy(dx: Theme.Bar.shadowRoom, dy: Theme.Bar.shadowRoom)))
    try shoot(root, size: root.bounds.size, as: "fix-problem-toast.png")
}
