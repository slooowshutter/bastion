import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

private struct A3761Host: Sendable {
    let calls = Shared<[String]>([])
    let id = BastionID.make()
    let owner = BastionID.make()
    let server = BastionID.make()
    let flow = BastionID.make()
    var key: AgentsProject.ID { .init(hostID: "rec-box", projectID: id) }

    var docs: BNMcpServer {
        .with {
            $0.serverID = server
            $0.name = "docs"
            $0.enabled = true
            $0.transport = .http
            $0.auth = .oauth
            $0.state = .needsLogin
            $0.error = "The login expired. Log in again."
            $0.url = "https://docs.example.invalid/hidden-page"
        }
    }

    var snapshot: BNHostSnapshot {
        .with {
            $0.organizations = [.with { $0.organizationID = owner; $0.name = "Studio" }]
            $0.projects = [.with { $0.projectID = id; $0.organizationID = owner; $0.name = "Journal"; $0.kind = .git }]
            $0.mcpServers = [docs]
        }
    }

    func answer(_ command: BNCommand) -> BNCommandResult.OneOf_Result? {
        switch command.body {
        case .beginMcpLogin(let request):
            calls.change { $0.append(request.serverID == server ? "login" : "wrong") }
            return .mcpLogin(.with {
                $0.flowID = flow
                $0.authorizeURL = "https://example.invalid/login?state=testing&port=\(request.redirectPort)"
            })
        case .finishMcpLogin(let request):
            let valid = request.serverID == server && request.flowID == flow && request.state == "testing" && request.code == "fixture"
            calls.change { $0.append(valid ? "finish" : "wrong") }
            var result = docs
            result.state = .connecting
            result.error = ""
            return .mcpServer(result)
        case .setToolState, .removeMcpServer, .reconnectMcpServer:
            calls.change { $0.append("unexpected") }
            return .done(.init())
        default: return nil
        }
    }

    @MainActor func run(_ body: @MainActor (AppModel, DockAppHost, DashboardController, DashboardToolsSource, DashboardHub) async throws -> Void) async throws {
        try await withFixApp(snapshot: snapshot, answer: { answer($0) }) { app, dock in
            try await a35Until("the live project") { app.work.hosts().first?.work.projects.first?.projectID == id }
            let board = try #require(dock.controller.dashboard)
            let model = board.model
            model.registeredApp = { [weak app] in app }
            model.layout = { .notion }
            let source = DashboardToolsSource.app(app)
            DashboardToolsSource.register(source, for: model)
            let hub = try #require(source.hub)
            NeedsYouWork.register(NeedsYouWork(model: model, source: .app(app)), for: model)
            dock.controller.home.show(page: .overview)
            board.view.frame = NSRect(x: 0, y: 0, width: 900, height: 1100)
            board.view.layoutSubtreeIfNeeded()
            try await body(app, dock, board, source, hub)
        }
    }
}

@MainActor @Test func a3761_replacementsUnknownAndMissingServersNeverEnableStaleLogin() async throws {
    let host = A3761Host()
    try await host.run { app, _, board, _, hub in
        let visit = UUID()
        let id = host.key
        hub.watchProject(id, visit: visit)
        @MainActor func rows() -> [DashboardHub.Server]? { hub.report(id, visit: visit) }
        @MainActor func replace(_ values: [BNMcpServer]) {
            app.hosts[id.hostID]?.tools.apply(snapshot: .with { $0.mcpServers = values })
            hub.refresh()
        }
        let initial = try #require(rows()?.first)
        #expect(initial.expired && initial.name == "docs")
        let old = try #require(initial.review)
        var updated = host.docs
        updated.url = "https://docs.example.invalid/replaced"
        replace([updated])
        old()
        #expect(board.model.page == .overview)
        replace([host.docs, updated])
        #expect(rows() == nil)
        replace([])
        #expect(rows()?.isEmpty == true)
        updated.error = ""
        replace([updated])
        let fresh = try #require(rows()?.first)
        #expect(!fresh.expired && fresh.review != nil)
        updated.auth = .none
        replace([updated])
        #expect(rows()?.first?.review == nil)
        updated.state = .failed
        replace([updated])
        let retry = try #require(rows()?.first?.review)
        app.hosts[id.hostID]?.welcomeHostID = "another-host"
        retry()
        #expect(rows() == nil && board.model.page == .overview)
        #expect(host.calls.value.isEmpty)
    }
}

@MainActor @Test func a3761_projectNavigatesToToolsAndOnlyTheSecondClickOpensTheBrowser() async throws {
    let host = A3761Host()
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let kit: NSObject = NSApplication.shared
    let previous = kit.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    _ = kit.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: true), with: key)
    defer { _ = kit.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: previous), with: key) }
    try await host.run { app, dock, board, source, hub in
        var redirect: URL?
        app.openLoginPage = { url in
            let port = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "port" })?.value
            if let port { redirect = URL(string: "http://127.0.0.1:\(port)/callback?code=fixture&state=testing") }
        }
        let model = board.model
        model.titleProject = host.key
        @MainActor func review() -> AnyObject? {
            board.view.layoutSubtreeIfNeeded()
            var nodes: [AnyObject] = [board.view]
            var seen = Set<ObjectIdentifier>()
            while let element = nodes.popLast() {
                if !seen.insert(ObjectIdentifier(element)).inserted { continue }
                if element.accessibilityIdentifier?() == "home.project.tools.review.docs" { return element }
                nodes += ((element.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
            }
            return nil
        }
        try await a35Until("review in Tools") { review() != nil && !model.needsYou.cover.covered }
        #expect(review()?.accessibilityLabel?()?.contains("Sign in again") == true)
        Attachment.record(try Snapshotter.png(of: board.view, size: board.view.frame.size), named: "a3761-project.png")
        let wide = board.view.frame
        board.view.frame = NSRect(x: 0, y: 0, width: 360, height: 1280)
        board.view.layoutSubtreeIfNeeded()
        Attachment.record(try Snapshotter.png(of: board.view, size: board.view.frame.size), named: "a3761-project-narrow.png")
        board.view.frame = wide
        try await a35Until("review after resize") { review() != nil && !model.needsYou.cover.covered }
        #expect(host.calls.value.isEmpty)
        try #require(review()?.accessibilityPerformPress?() == true)
        let id = host.key.hostID
        try await a35Until("exact server on the selected Mac") {
            board.view.layoutSubtreeIfNeeded()
            return model.page == .tools && source.chosenHost == id && source.part == .servers && hub.highlighted(on: id) == "docs"
                && find(board.view, "dashboard.tools.recover.docs") != nil
        }
        #expect(host.calls.value.isEmpty && redirect == nil)
        let login = try #require(find(board.view, "dashboard.tools.recover.docs") as? NSButton)
        try #require(login.accessibilityPerformPress())
        let row = try #require(DashboardToolsServer.make(servers: [host.docs], lists: []).first)
        try await a35Until("browser opened") { redirect != nil && hub.row(row, on: id)?.progress == "Waiting for docs in your browser" }
        #expect(host.calls.value == ["login"])
        let callback = try #require(redirect)
        URLSession.shared.dataTask(with: callback).resume()
        try await a35Until("callback completed") { !app.loginRunning }
        #expect(host.calls.value == ["login", "finish"])
        var ready = host.docs
        ready.state = .ready
        ready.error = ""
        ready.toolCount = 4
        app.hosts[id]?.tools.apply(snapshot: .with { $0.mcpServers = [ready] })
        hub.refresh()
        try await a35Until("confirmed server status") { dock.controller.palette.shownToast == "docs is connected on Box: 4 tools" }
    }
}
