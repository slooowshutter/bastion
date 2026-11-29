import AppKit
import Foundation
import BastionKit
import Testing

@testable import BastionMacUI

// Acceptance tests of card A408: the wiring of part 4 in the window
// (CONTRACTS-4.md 6.1, 8.5, 11, 14.2). The login flow runs against a
// scripted host in memory and the real catcher on 127.0.0.1.

private let fast = ConnectionTiming(pingInterval: 30, handshakeTimeout: 5, probeTimeout: 0.2, reconnectDelays: [0])

/// Card A971c. The login's wait in this test, its own: the page must open within it from the catcher's bind, and
/// under the whole suite this test's turns of the main actor came minutes late (522 s in all in train 6). Alone the
/// login takes a fraction of a second; the wait only bounds a failure.
private let a408LoginWait: TimeInterval = 900

/// A host in memory for one connection. It answers `begin_mcp_login` with
/// a login page whose `redirect_uri` holds the port of the catcher, and
/// `finish_mcp_login` with the server ready. It keeps every command.
private actor LoginHost {
    private var queue: [Data?] = []
    private var waiter: CheckedContinuation<Data?, Never>?
    private var open = true
    private(set) var commands: [BNCommand] = []
    private let page: String
    /// Card A971c. How late the answer to `begin_mcp_login` comes: a host that was offline.
    private let beginDelay: Duration

    init(page: String, beginDelay: Duration = .zero) {
        self.page = page
        self.beginDelay = beginDelay
    }

    func next() async -> Data? {
        if !queue.isEmpty { return queue.removeFirst() }
        guard open else { return nil }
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

    func close() {
        guard open else { return }
        open = false
        push(nil)
    }

    func received(_ frame: Data) {
        guard open, case .message(let message)? = try? FrameCodec.decodeFromClient(frame) else { return }
        var reply = BNHostMessage()
        switch message.body {
        case .hello:
            reply.welcome.protocol = 1
        case .ping(let ping):
            reply.pong.nonce = ping.nonce
        case .command(let command):
            commands.append(command)
            reply.commandResult.commandID = command.commandID
            switch command.body {
            case .beginMcpLogin(let begin)?:
                var login = BNMcpLogin()
                login.flowID = "flow-1"
                let redirect = "http://127.0.0.1:\(begin.redirectPort)/callback".addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
                login.authorizeURL = "\(page)?response_type=code&state=st-1&redirect_uri=\(redirect)"
                reply.commandResult.mcpLogin = login
                if beginDelay > .zero, let frame = try? FrameCodec.encode(reply) {
                    let delay = beginDelay
                    Task {
                        try? await Task.sleep(for: delay)
                        self.push(frame)
                    }
                    return
                }
            case .finishMcpLogin(let finish)?:
                var server = BNMcpServer()
                server.serverID = finish.serverID
                server.name = "notion"
                server.state = .ready
                reply.commandResult.mcpServer = server
            default:
                reply.commandResult.done = BNDone()
            }
        default:
            return
        }
        if let frame = try? FrameCodec.encode(reply) { push(frame) }
    }
}

private struct LoginDialer: TransportDialer {
    let host: LoginHost
    func dial() async throws -> any Transport { LoginTransport(host: host) }
}

private struct LoginTransport: Transport {
    let host: LoginHost
    func send(_ frame: Data) async throws { await host.received(frame) }
    func receive() async throws -> Data? { await host.next() }
    func close() async { await host.close() }
}

@MainActor
private final class Opened {
    var urls: [URL] = []
}

/// What a browser does with the login page: it follows the redirect to the catcher.
private func followRedirect(of page: URL, code: String, state: String) {
    guard let items = URLComponents(url: page, resolvingAgainstBaseURL: false)?.queryItems,
        let redirect = items.first(where: { $0.name == "redirect_uri" })?.value,
        let url = URL(string: "\(redirect)?code=\(code)&state=\(state)")
    else { return }
    URLSession.shared.dataTask(with: url).resume()
}

@MainActor @Test func a408_toolsDrawerOpensFromIconBar() throws {
    // Card A920: Tools is a tab of the dock, closed until it is asked for
    // (design 15's icon bar); asked, it comes forward with the chat's tools.
    let tools = try Fixture.chatTools()
    let window = try FixtureDock.chat()
    #expect(window.view.model.group(holding: "tools") == nil && window.view.panel("tools") != nil)
    window.show(.tools)
    #expect(window.view.model.group(holding: "tools")?.active == "tools")
    #expect(window.view.panel("tools")?.title == "Tools")
    let body = try #require(window.dock.panelView("tools").flatMap { find($0, ReviewID.drawerBody) })
    for entry in tools.tools where !entry.key.hasPrefix("server:") {
        #expect(find(body, ToolsDrawerID.row(entry.key)) != nil, "\(entry.key)")
    }
}

@MainActor @Test func a408_loginFlowSendsFinish() async throws {
    let serverURL = try #require(URL(string: "https://mcp.notion.com/mcp"))
    let host = LoginHost(page: "https://mcp.notion.com/authorize")
    let connection = Connection(dialer: LoginDialer(host: host), credentials: Credentials(deviceID: "d", token: "t", build: "b"), timing: fast)
    await connection.start()
    let opened = Opened()
    // The lead (18 Nov, and 20 Nov: 30 ran out in train 2): 5 seconds ran out now and then under the whole
    // suite, which runs to its end since A920; the browser's redirect is local and quick alone. Card A971c: the
    // test's own wait (`a408LoginWait`).
    let server = try await McpLoginFlow.run(serverID: "s1", serverURL: serverURL, on: connection, wait: a408LoginWait) { url in
        opened.urls.append(url)
        followRedirect(of: url, code: "code-1", state: "st-1")
    }
    #expect(server.serverID == "s1" && server.state == .ready)
    #expect(opened.urls.count == 1 && opened.urls.first?.host == "mcp.notion.com")
    let bodies = await host.commands.compactMap(\.body)
    #expect(bodies.count == 2)
    if case .beginMcpLogin(let begin)? = bodies.first {
        #expect(begin.serverID == "s1" && begin.redirectPort != 0)
        #expect(opened.urls.first?.absoluteString.contains("127.0.0.1%3A\(begin.redirectPort)") == true)
    } else {
        Issue.record("first: \(bodies)")
    }
    if case .finishMcpLogin(let finish)? = bodies.last {
        #expect(finish.serverID == "s1" && finish.flowID == "flow-1" && finish.code == "code-1" && finish.state == "st-1" && finish.error.isEmpty)
    } else {
        Issue.record("last: \(bodies)")
    }
    await connection.stop()

    // A login page that is not https is never opened, and nothing is finished.
    let bad = LoginHost(page: "http://login.example.com/authorize")
    let second = Connection(dialer: LoginDialer(host: bad), credentials: Credentials(deviceID: "d", token: "t", build: "b"), timing: fast)
    await second.start()
    let never = Opened()
    await #expect(throws: (any Error).self) {
        _ = try await McpLoginFlow.run(serverID: "s1", serverURL: serverURL, on: second, wait: 5) { never.urls.append($0) }
    }
    #expect(never.urls.isEmpty)
    #expect(!(await bad.commands.contains { if case .finishMcpLogin? = $0.body { true } else { false } }))
    await second.stop()
}

/// Card A971c. A host that answers `begin_mcp_login` after the catcher's wait (it was offline): the catcher has
/// closed, so the login page is not opened, nothing is finished, and the sheet says why.
@MainActor @Test func a408_aHostThatAnswersAfterTheCatcherClosedOpensNoPage() async throws {
    let serverURL = try #require(URL(string: "https://mcp.notion.com/mcp"))
    let host = LoginHost(page: "https://mcp.notion.com/authorize", beginDelay: .seconds(1))
    let connection = Connection(dialer: LoginDialer(host: host), credentials: Credentials(deviceID: "d", token: "t", build: "b"), timing: fast)
    await connection.start()
    let opened = Opened()
    await #expect(throws: McpLoginFlow.LateHost.self) {
        _ = try await McpLoginFlow.run(serverID: "s1", serverURL: serverURL, on: connection, wait: 0.3) { opened.urls.append($0) }
    }
    #expect(opened.urls.isEmpty)
    #expect(!(await host.commands.contains { if case .finishMcpLogin? = $0.body { true } else { false } }))
    #expect(AppModel.text(of: McpLoginFlow.LateHost()) == "The host answered too late to log in. Try again.")
    await connection.stop()
}

@MainActor @Test func a408_deviceSwitchesInHostMenu() throws {
    var changes: [DeviceToolSwitches] = []
    let menu = HostChipMenu.addDeviceItems(to: nil, hostName: "Home Mac", switches: DeviceToolSwitches()) { changes.append($0) }
    let device = try #require(menu.items.first { $0.identifier?.rawValue == HostChipMenuID.deviceTool })
    let always = try #require(menu.items.first { $0.identifier?.rawValue == HostChipMenuID.allowAlways })
    #expect(device.title == "Let agents on Home Mac run commands on this Mac" && device.state == .off)
    #expect(always.title == "Allow 'Always' for Home Mac" && always.state == .off && !always.isEnabled)
    menu.performActionForItem(at: menu.index(of: device))
    #expect(changes == [DeviceToolSwitches(enabled: true, allowAlways: false)])

    // On: "Always" can be picked; turning the first off keeps "Always" as it was.
    changes = []
    let on = HostChipMenu.addDeviceItems(to: nil, hostName: "Home Mac", switches: DeviceToolSwitches(enabled: true, allowAlways: true)) { changes.append($0) }
    let onDevice = try #require(on.items.first { $0.identifier?.rawValue == HostChipMenuID.deviceTool })
    let onAlways = try #require(on.items.first { $0.identifier?.rawValue == HostChipMenuID.allowAlways })
    #expect(onDevice.state == .on && onAlways.state == .on && onAlways.isEnabled)
    on.performActionForItem(at: on.index(of: onAlways))
    on.performActionForItem(at: on.index(of: onDevice))
    #expect(changes == [DeviceToolSwitches(enabled: true, allowAlways: false), DeviceToolSwitches(enabled: false, allowAlways: true)])

    // Added to a menu that has items: after a separator.
    let existing = NSMenu()
    existing.addItem(withTitle: "Screen Sharing", action: nil, keyEquivalent: "")
    let joined = HostChipMenu.addDeviceItems(to: existing, hostName: "Home Mac", switches: DeviceToolSwitches()) { _ in }
    #expect(joined === existing && joined.items.count == 4 && joined.items[1].isSeparatorItem)
}

@MainActor @Test func a408_fixtureScreenshotHasToolsDrawer() throws {
    let tools = try Fixture.chatTools()
    #expect(try Fixture.mcpServers().count == 5 && !(try Fixture.subAgents().isEmpty))
    #expect(try Fixture.deviceRequest().command.contains("\u{202E}"))
    let window = try FixtureDock.chat(drawer: .tools)
    let root = window.root
    let size = Theme.Metric.referenceSize
    #expect(window.view.panel("tools")?.title == "Tools")
    let body = try #require(window.dock.panelView("tools").flatMap { find($0, ReviewID.drawerBody) })
    #expect(find(body, ToolsDrawerID.group("notion")) != nil && find(body, ToolsDrawerID.row(tools.tools[0].key)) != nil)
    let png = try Snapshotter.png(of: root, size: size)
    try png.write(to: shotsDir.appendingPathComponent("a408-tools-drawer.png"))
    #expect(inkShare(of: png, background: Theme.Color.bg) > 0.01)
}
