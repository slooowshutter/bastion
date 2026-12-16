import AppKit
import BastionKit
import Testing
import os
@testable import BastionMacUI

private let login4657 = "Log in to use this server."

private func server4657(_ name: String, _ state: BNMcpServerState) -> BNMcpServer {
    .with {
        $0.serverID = BastionID.make()
        $0.name = name
        $0.enabled = state != .off
        $0.transport = .http
        $0.auth = .oauth
        $0.state = state
        $0.toolCount = 2
        $0.error = "Do not display this diagnostic"
    }
}

private func tools4657(_ chat: String) -> BNChatTools {
    .with {
        $0.chatID = chat
        $0.builtinKnown = true
        $0.tools = [
            .with {
                $0.key = "server:maps"; $0.name = "maps"; $0.server = "maps"
                $0.origin = .outside; $0.scope = .workspace; $0.state = .on
            },
            // A server without an explicit scope has tools but no switch of its own.
            .with {
                $0.key = "hub:places__find"; $0.name = "mcp__bastion__places__find"; $0.server = "places"
                $0.origin = .outside; $0.scope = .default; $0.state = .on
            }
        ]
    }
}

@MainActor private func labels4657(_ view: NSView, _ name: String) throws -> [NSTextField] {
    let group = try #require(find(view, ToolsDrawerID.group(name)))
    return group.subviews.compactMap { $0 as? NSTextField }
}

@MainActor @Test func a4657_currentServerStatesUseAVisibleWarningAndAccessibleName() throws {
    var model = ToolsDrawerModel(
        tools: tools4657(BastionID.make()), agentName: "Claude Code",
        servers: [server4657("places", .connecting), server4657("maps", .needsLogin)])
    model.readingID = UUID()
    let view = ToolsDrawerView(model: model)
    let window = host(view, size: NSSize(width: 210, height: 460))
    defer { window.close() }
    var actions: [ToolsDrawerAction] = []
    view.onAction = { actions.append($0) }
    let maps = try labels4657(view, "maps")
    try #require(maps.map(\.stringValue) == ["maps", login4657])
    #expect(maps[0].accessibilityLabel() == "maps, \(login4657)")
    #expect(maps[1].toolTip == "maps, \(login4657)")
    #expect(maps[1].frame.width >= fittedSize(maps[1]).width)
    let toggle = try #require(find(view, ToolsDrawerID.toggle("server:maps")) as? NSSwitch)
    let menu = try #require(find(view, ToolsDrawerID.menu("server:maps")) as? NSPopUpButton)
    #expect(!maps[1].frame.intersects(menu.frame))
    #expect(!maps[1].frame.intersects(toggle.frame) && toggle.state == .on)
    let places = try labels4657(view, "places")
    #expect(places.map(\.stringValue) == ["places"])
    #expect(places.first?.accessibilityLabel() == "places, Connecting…")
    #expect(find(view, ToolsDrawerID.dot("places"))?.toolTip == "places, Connecting…")

    model.servers[0].state = .needsLogin
    model.servers[1].state = .ready
    view.model = model
    let ready = try labels4657(view, "maps")
    #expect(ready.map(\.stringValue) == ["maps"])
    #expect(ready.first?.toolTip == "maps, Ready · 2 tools")
    let warning = try labels4657(view, "places")
    #expect(warning.map(\.stringValue) == ["places", login4657])
    #expect(find(view, ToolsDrawerID.toggle("server:places")) == nil)
    model.servers[0].state = .failed
    model.servers[1].state = .off
    model.servers[1].enabled = false
    view.model = model
    #expect(find(view, ToolsDrawerID.dot("places"))?.toolTip == "places, Failed")
    #expect(find(view, ToolsDrawerID.dot("maps"))?.toolTip == "maps, Off")
    #expect(actions.isEmpty)
    try #require(press(view, ToolsDrawerID.toggle("server:maps")))
    #expect(actions == [.set(key: "server:maps", state: .off)])
}

@MainActor @Test func a4657_ambiguousMissingAndOrganizationReportsMakeNoLoginClaim() throws {
    let report = server4657("maps", .needsLogin)
    var alias = report
    alias.name = "places"
    var invalid = report
    invalid.auth = .none
    let tools = tools4657(BastionID.make())
    var model = ToolsDrawerModel(tools: tools, agentName: "Claude Code", servers: [report])
    let view = ToolsDrawerView(model: model)
    let initial = try labels4657(view, "maps")
    #expect(initial.map(\.stringValue) == ["maps"])
    model.readingID = UUID()
    let cases: [[BNMcpServer]] = [
        [], [alias], [invalid], [report, alias], [report, server4657("maps", .ready)],
        [server4657("maps", .unspecified)], [server4657("maps", .UNRECOGNIZED(81))]
    ]
    for reports in cases {
        model.servers = reports
        view.model = model
        let fields = try labels4657(view, "maps")
        #expect(fields.map(\.stringValue) == ["maps"])
        #expect(fields.first?.toolTip == nil && find(view, ToolsDrawerID.dot("maps"))?.toolTip == nil)
    }
    view.model = AppModel.organizationToolsModel(listed: tools, servers: [report])
    let organization = try labels4657(view, "maps")
    #expect(organization.map(\.stringValue) == ["maps"])
    #expect(find(view, ToolsDrawerID.choose("server:maps"))?.toolTip == ToolsDrawerID.unknownText)
    #expect(find(view, ToolsDrawerID.toggle("server:maps")) == nil)
}

@MainActor @Test func a4657_realDrawerRetiresTheWarningWithItsHost() async throws {
    let org = BastionID.make(), project = BastionID.make(), workspace = BastionID.make(), chat = BastionID.make()
    let snapshot = BNHostSnapshot.with { snapshot in
        snapshot.organizations = [.with { $0.organizationID = org; $0.createdMs = 1; $0.name = "Team" }]
        snapshot.projects = [.with {
            $0.projectID = project; $0.organizationID = org; $0.createdMs = 2; $0.name = "Alpine"; $0.kind = .git
        }]
        snapshot.workspaces = [.with {
            $0.workspaceID = workspace; $0.projectID = project; $0.createdMs = 3; $0.state = .ready; $0.name = "Trail"
        }]
        snapshot.chats = [.with {
            $0.chatID = chat; $0.workspaceID = workspace; $0.createdMs = 4; $0.agent = "claude"; $0.state = .idle
        }]
        snapshot.mcpServers = [server4657("maps", .needsLogin)]
    }
    let reads = OSAllocatedUnfairLock(initialState: [String]())
    try await withFixApp(snapshot: snapshot, answer: { command in
        guard case .listChatTools(let request) = command.body else { return nil }
        reads.withLock { $0.append(request.chatID) }
        return .chatTools(tools4657(request.chatID))
    }) { app, dock in
        let machine = "rec-box"
        try await a35Until("verified host and tools snapshot") {
            LiveMachineTarget.resolve(machine, in: app) != nil && app.hosts[machine]?.tools.servers == snapshot.mcpServers
        }
        app.work.show(workspaceID: workspace, onHost: machine)
        app.chat.show(chat, inWorkspace: workspace)
        #expect(reads.withLock { $0 }.isEmpty)
        dock.reviewHost.show(.tools)
        dock.rootView.layoutSubtreeIfNeeded()
        try await a35Until("current drawer") { app.toolsDrawerModel() != nil && app.drawerTools?.reading == false }
        app.render()
        dock.rootView.layoutSubtreeIfNeeded()
        let panel = try #require(dock.panelView("tools"))
        let fields = try labels4657(panel, "maps")
        #expect(fields.map(\.stringValue) == ["maps", login4657])
        app.hosts[machine]?.connectionState = .disconnected
        app.render()
        #expect(app.toolsDrawerModel() == nil)
        #expect(find(panel, ToolsDrawerID.group("maps")) == nil)
        #expect(reads.withLock { $0 } == [chat])
    }
}
