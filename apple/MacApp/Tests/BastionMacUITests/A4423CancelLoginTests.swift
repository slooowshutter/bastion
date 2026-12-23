import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

private struct A4423Host: Sendable {
    let calls = Shared<[String]>([])
    let server = BNMcpServer.with {
        $0.serverID = BastionID.make()
        $0.name = "docs"
        $0.enabled = true
        $0.transport = .http
        $0.auth = .oauth
        $0.state = .needsLogin
        $0.url = "https://docs.example.invalid/mcp"
    }

    func answer(_ command: BNCommand) -> BNCommandResult.OneOf_Result? {
        switch command.body {
        case .beginMcpLogin(let request):
            calls.change { $0.append(request.serverID == server.serverID ? "begin" : "wrong server") }
            return .mcpLogin(.with {
                $0.flowID = BastionID.make()
                $0.authorizeURL = "https://example.invalid/login?state=testing&port=\(request.redirectPort)"
            })
        case .finishMcpLogin(let request):
            let correct = request.serverID == server.serverID && request.state == "testing" && request.code == "fixture"
            calls.change { $0.append(correct ? "finish" : "wrong login") }
            var reply = server
            reply.state = .connecting
            return .mcpServer(reply)
        case .setToolState, .removeMcpServer, .reconnectMcpServer:
            calls.change { $0.append("unexpected") }
            return .done(.init())
        default: return nil
        }
    }
}

@MainActor @Test func a4423_cancelIsBoundToTheBrowserWaitAndLeavesTheNextLoginAlone() async throws {
    let host = A4423Host()
    try await withFixApp(snapshot: .with { $0.mcpServers = [host.server] }, answer: { host.answer($0) }) { app, dock in
        let id = "rec-box"
        let board = try #require(dock.controller.dashboard)
        board.model.registeredApp = { [weak app] in app }
        let source = DashboardToolsSource.app(app)
        source.part = .servers
        DashboardToolsSource.register(source, for: board.model)
        let hub = try #require(source.hub)
        let item = try #require(DashboardToolsServer.make(servers: [host.server], lists: []).first)
        @MainActor func row() -> DashboardHub.Row? { hub.row(item, on: id) }
        @MainActor func button() -> NSButton? {
            board.view.layoutSubtreeIfNeeded()
            return find(board.view, "dashboard.tools.cancel.docs") as? NSButton
        }

        var callback: URL?
        app.openLoginPage = { page in
            let port = URLComponents(url: page, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "port" }
            if let number = port?.value.flatMap(UInt16.init) {
                callback = URL(string: "http://127.0.0.1:\(number)/callback?code=fixture&state=testing")
            }
        }
        defer { hub.show(nil) }
        dock.controller.home.show(page: .tools)
        board.view.frame = NSRect(x: 0, y: 0, width: 900, height: 1100)
        board.view.layoutSubtreeIfNeeded()
        hub.show(id)
        try await a35Until("the selected Mac offers login") { row()?.title == "Log in" }
        let begin = try #require(row())
        begin.run()
        #expect(row()?.browserVisit == nil)
        try await a35Until("the browser opens and offers Cancel") {
            callback != nil && button() != nil && !board.model.needsYou.cover.covered
        }
        let waiting = try #require(row())
        let first = try #require(waiting.browserVisit)
        #expect(waiting.progress == "Waiting for docs in your browser")
        #expect(hub.row(item, on: "other") == nil)
        var other = host.server
        other.url = "https://another.example.invalid/mcp"
        let stale = try #require(DashboardToolsServer.make(servers: [other], lists: []).first)
        #expect(hub.row(stale, on: id)?.browserVisit == nil)
        board.model.needsYou.windowHidden = true
        waiting.run()
        board.model.needsYou.windowHidden = false
        #expect(row()?.browserVisit == first)
        let cover = NSView(frame: dock.controller.root.bounds)
        dock.controller.root.addSubview(cover)
        waiting.run()
        cover.removeFromSuperview()
        #expect(row()?.browserVisit == first)
        try await a35Until("the tools page is uncovered again") { button() != nil && !board.model.needsYou.cover.covered }
        let cancel = try #require(button())
        #expect(cancel.accessibilityLabel() == "Cancel login for docs")
        try #require(cancel.accessibilityPerformPress())
        #expect(app.loginRunning)
        #expect(row()?.browserVisit == nil)
        waiting.run()
        try await a35Until("the cancelled task releases the login lock") { !app.loginRunning }
        #expect(row()?.title == "Log in" && row()?.problem == nil)
        #expect(host.calls.value == ["begin"])

        callback = nil
        let restart = try #require(row())
        restart.run()
        try await a35Until("the next browser visit") { callback != nil && row()?.browserVisit != nil }
        let retry = try #require(row())
        #expect(retry.browserVisit != first)
        waiting.run()
        #expect(row()?.browserVisit == retry.browserVisit && app.loginRunning)
        let redirect = try #require(callback)
        URLSession.shared.dataTask(with: redirect).resume()
        try await a35Until("the browser has returned") { row()?.browserVisit == nil }
        retry.run()
        try await a35Until("the login has finished") { !app.loginRunning }
        #expect(host.calls.value == ["begin", "begin", "finish"])
        #expect(row()?.progress == "Logging in…")
        #expect(row()?.title == nil)
    }
}
