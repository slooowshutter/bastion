import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

private struct HubServer48: Sendable {
    let calls = Shared<[String]>([])
    let id = BastionID.make()
    let flow = BastionID.make()
    var refuses = false
    var oauth = false
    var unsafePage = false
    var server: BNMcpServer {
        .with {
            $0.serverID = id
            $0.name = "docs"
            $0.enabled = true
            $0.transport = .http
            $0.auth = oauth ? .oauth : .none
            $0.state = oauth ? .needsLogin : .failed
            $0.url = "https://docs.example.invalid/mcp"
        }
    }

    func answer(_ command: BNCommand) -> BNCommandResult.OneOf_Result? {
        var listed = server
        listed.state = .connecting
        switch command.body {
        case .reconnectMcpServer(let request):
            calls.change { $0.append(request.serverID == id ? "retry" : "mismatch") }
            if refuses {
                return .error(.with { $0.code = .failedPrecondition; $0.message = "Private host diagnostic" })
            }
            return .mcpServer(listed)
        case .beginMcpLogin(let request):
            calls.change { $0.append(request.serverID == id ? "login" : "mismatch") }
            return .mcpLogin(.with {
                $0.flowID = flow
                $0.authorizeURL = unsafePage ? "file:///untrusted" : "https://example.invalid/login?state=testing&port=\(request.redirectPort)"
            })
        case .finishMcpLogin(let request):
            let valid = request.serverID == id && request.flowID == flow && request.state == "testing" && request.code == "fixture"
            calls.change { $0.append(valid ? "finish" : "mismatch") }
            return .mcpServer(listed)
        default: return nil
        }
    }
}

@MainActor private struct HubScene48 {
    let app: AppModel
    let dock: DockAppHost
    let source: DashboardToolsSource
    let hub: DashboardHub
    let board: DashboardController
    let server: BNMcpServer
    let id = "rec-box"

    init(app: AppModel, dock: DockAppHost, server: BNMcpServer) throws {
        self.app = app
        self.dock = dock
        self.server = server
        board = try #require(dock.controller.dashboard)
        let model = board.model
        model.registeredApp = { [weak app] in app }
        source = .app(app)
        source.part = .servers
        DashboardToolsSource.register(source, for: model)
        hub = try #require(source.hub)
        dock.controller.home.show(page: .tools)
        board.view.frame = NSRect(x: 0, y: 0, width: 900, height: 1100)
        board.view.layoutSubtreeIfNeeded()
        hub.show(id)
    }

    var action: DashboardHub.Row? {
        guard let item = DashboardToolsServer.make(servers: [server], lists: []).first else { return nil }
        return hub.row(item, on: id)
    }

    func show(_ servers: [BNMcpServer]) {
        app.hosts[id]?.tools.apply(snapshot: .with { $0.mcpServers = servers })
        hub.refresh()
    }

    func button() -> NSButton? {
        board.view.layoutSubtreeIfNeeded()
        return find(board.view, "dashboard.tools.recover.docs") as? NSButton
    }
}

@MainActor private func withHub48(
    _ host: HubServer48, _ test: @MainActor (HubScene48) async throws -> Void
) async throws {
    try await withFixApp(snapshot: .with { $0.mcpServers = [host.server] }, answer: { host.answer($0) }) { app, dock in
        let scene = try HubScene48(app: app, dock: dock, server: host.server)
        app.openLoginPage = { _ in Issue.record("Unexpected login page") }
        try await a35Until("the action is bound to the server") { scene.action?.title != nil }
        #expect(host.calls.value.isEmpty)
        try await test(scene)
        scene.hub.show(nil)
    }
}

@MainActor @Test func a3648_aRealRetryWaitsForTheStreamAndShowsVerifiedCount() async throws {
    let host = HubServer48()
    try await withHub48(host) { scene in
        let first = try #require(scene.action)
        #expect(first.title == "Try again")
        Attachment.record(try Snapshotter.png(of: scene.board.view, size: scene.board.view.frame.size), named: "a3648-hub.png")
        try await a35Until("the live retry button") { scene.button() != nil }
        let button = try #require(scene.button())
        #expect(button.accessibilityLabel() == "Try again for docs")
        try #require(button.accessibilityPerformPress())
        first.run()
        #expect(scene.action?.progress == "Connecting…")
        try await a35Until("one retry") { !host.calls.value.isEmpty }
        #expect(scene.dock.controller.palette.shownToast?.contains("connected on Box") != true)
        var current = host.server
        current.state = .connecting
        scene.show([current])
        current.state = .ready
        current.toolCount = 8
        scene.show([current])
        try await a35Until("connected server count") {
            scene.dock.controller.palette.shownToast == "docs is connected on Box: 8 tools"
        }
        #expect(host.calls.value == ["retry"])
        #expect(scene.action == nil)
    }
}

@MainActor @Test func a3648_oldActionsCannotHitAnotherServerOrAnotherMac() async throws {
    let host = HubServer48(refuses: true)
    try await withHub48(host) { scene in
        let original = try #require(scene.action)
        var other = host.server
        other.url = "https://docs.example.invalid/changed-target"
        scene.show([other])
        original.run()
        scene.show([host.server, other])
        #expect(scene.action == nil)
        scene.show([host.server])
        original.run()
        let current = try #require(scene.action)
        scene.app.hosts[scene.id]?.welcomeHostID = "other"
        current.run()
        #expect(scene.action == nil)
        scene.app.hosts[scene.id]?.welcomeHostID = "host-box"
        scene.hub.refresh()
        #expect(host.calls.value.isEmpty)
        let retry = try #require(scene.action)
        retry.run()
        try await a35Until("a fixed refusal message") { scene.action?.problem != nil }
        #expect(scene.action?.problem?.contains("Private") == false)
        #expect(scene.action?.title == "Try again")
        #expect(host.calls.value == ["retry"])
    }
}

@MainActor @Test func a3648_loginUsesTheCatcherOnceAndCannotFollowAReplacement() async throws {
    for replace in [false, true] {
        let host = HubServer48(oauth: true)
        try await withHub48(host) { scene in
            var opened = 0
            scene.app.openLoginPage = { page in
                opened += 1
                if replace {
                    var changed = host.server
                    changed.url = "https://docs.example.invalid/another"
                    scene.show([changed])
                    return
                }
                let items = URLComponents(url: page, resolvingAgainstBaseURL: false)?.queryItems
                guard let port = items?.first(where: { $0.name == "port" })?.value.flatMap(UInt16.init),
                      let redirect = URL(string: "http://127.0.0.1:\(port)/callback?code=fixture&state=testing")
                else { Issue.record("No local callback"); return }
                URLSession.shared.dataTask(with: redirect).resume()
            }
            defer { scene.app.openLoginPage = { _ in } }
            let login = try #require(scene.action)
            #expect(login.title == "Log in")
            login.run()
            login.run()
            #expect(scene.action?.progress == "Logging in…")
            try await a35Until("the browser callback finished or stopped") { !scene.app.loginRunning }
            #expect(opened == 1)
            if !replace {
                #expect(scene.action?.progress == "Logging in…")
                var update = host.server
                update.state = .connecting
                scene.show([update])
                scene.show([host.server])
                #expect(scene.action?.title == "Log in")
            }
            #expect(host.calls.value == (replace ? ["login"] : ["login", "finish"]))
        }
    }
}

@MainActor @Test func a3648_refusesUntrustedPagesAndLeavesTheButtonUsable() async throws {
    let host = HubServer48(oauth: true, unsafePage: true)
    try await withHub48(host) { scene in
        let login = try #require(scene.action)
        scene.app.loginRunning = true
        login.run()
        #expect(host.calls.value.isEmpty)
        scene.app.loginRunning = false
        let next = try #require(scene.action)
        next.run()
        try await a35Until("the login page was refused") { !scene.app.loginRunning }
        #expect(host.calls.value == ["login"])
        #expect(scene.action?.title == "Log in")
        #expect(scene.action?.problem == McpLoginFlow.RefusedPage().description)
    }
}
