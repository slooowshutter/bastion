import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

private let mcpLink4384 = "?show=dashboard:tools&part=mcp"

@MainActor @Test func a4384_onlyReturnOpensServersAndKeepsTheChosenMac() throws {
    for layout in PageLayout.allCases {
        let scene = try A905Scene(theme: "graphite")
        let owner = scene.controller
        let bar = owner.palette
        defer { bar.close(); scene.finish() }
        owner.attachDashboardSample()
        let board = try #require(owner.dashboard)
        board.model.layout = { layout }
        let hosts = try #require(owner.work?.hosts())
        let chosen = try #require(hosts.dropFirst().first?.chip.id)
        var reads = 0
        let source = DashboardToolsSource(
            hosts: { reads += 1; return hosts }, statuses: { _ in [:] }, servers: { _ in [] },
            allowed: { _ in .notRead }, calls: { [] }, readTools: nil,
            openSettings: { _ in Issue.record("Opened Settings") }, openServers: { _ in Issue.record("Opened server settings") })
        source.chosenHost = chosen
        DashboardToolsSource.register(source, for: board.model)
        let history = bar.recentCommands
        for prefix in ["", "/"] {
            owner.home.show(page: .overview)
            source.part = .agents
            let before = reads
            bar.open(prefix + mcpLink4384, animated: false)
            #expect(bar.items.map(\.label) == ["Dashboard: Tools · MCP servers"])
            #expect(bar.items.first?.focus == nil && reads == before)
            #expect(board.model.page == .overview && source.part == .agents && source.chosenHost == chosen)
            let responder = try #require(scene.window.firstResponder)
            let event = try #require(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: scene.window.windowNumber, context: nil, characters: "\r",
                charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
            responder.keyDown(with: event)
            #expect(!bar.isOpen && !owner.home.isOn && board.isInFront && board.model.page == .tools)
            #expect(source.part == .servers && source.chosenHost == chosen)
            #expect(board.model.layout() == layout && bar.recentCommands == history)
        }
    }
}

@MainActor @Test func a4384_exactMCPPartRequiresToolsAndRejectsAmbiguousDestinations() throws {
    let scene = try A905Scene(theme: "graphite")
    let owner = scene.controller
    let bar = owner.palette
    defer { bar.close(); scene.finish() }
    owner.attachDashboard()
    let model = try #require(owner.dashboard?.model)
    model.registeredApp = { nil }
    bar.open(mcpLink4384, animated: false)
    #expect(bar.items.isEmpty && bar.note != nil)
    owner.attachDashboardSample()
    let source = try #require(DashboardToolsSource.of(model))
    bar.setText("> /" + mcpLink4384)
    #expect(bar.items.count == 1)
    for query in [mcpLink4384 + "&layout=" + model.layout().rawValue, mcpLink4384 + "&part=mcp",
                  mcpLink4384 + "#other", "https://example.invalid/" + mcpLink4384,
                  "?show=settings:agents&part=mcp", "?show=dashboard:agents&part=mcp",
                  "?show=dashboard:tools&part=MCP", "?show=dashboard:tools&part=tools",
                  "?show=dashboard:tools&layout=classic&part=mcp", "?show=dashboard:tools&part=%6dcp"] {
        bar.setText(query)
        bar.runSelected()
        #expect(bar.isOpen && bar.items.isEmpty && bar.note != nil && !bar.waitingForFiles)
        #expect(source.part == .agents && model.page == .overview)
    }
    bar.setText("?show=dashboard:tools")
    bar.runSelected()
    #expect(!bar.isOpen && model.page == .tools && source.part == .agents)
}

@MainActor @Test func a4384_noRetainedActionCanFollowAReplacementOrChangedTab() throws {
    let scene = try A905Scene(theme: "graphite")
    let other = try A905Scene(theme: "graphite")
    let owner = scene.controller
    let bar = owner.palette
    defer { bar.owner = owner; bar.close(); other.finish(); scene.finish() }
    owner.attachDashboardSample()
    let model = try #require(owner.dashboard?.model)
    model.layout = { .classic }
    let source = try #require(DashboardToolsSource.of(model))
    bar.open(mcpLink4384, animated: false)
    let first = try #require(bar.items.first)
    bar.owner = other.controller
    first.run()
    bar.owner = owner
    #expect(bar.isOpen && source.part == .agents && model.page == .overview)
    model.layout = { .notion }
    first.run()
    #expect(bar.isOpen && source.part == .agents && model.page == .overview)
    bar.setText(mcpLink4384)
    model.cameForward()
    bar.runSelected()
    #expect(bar.isOpen && source.part == .agents && model.page == .overview)
    bar.setText(mcpLink4384)
    source.chosenHost = try #require(owner.work?.hosts().first?.chip.id)
    bar.runSelected()
    #expect(bar.isOpen && source.part == .agents && model.page == .overview)
    bar.setText(mcpLink4384)
    let replacement = DashboardToolsSource.sample(work: try #require(owner.work), chat: try #require(owner.chat))
    replacement.chosenHost = source.chosenHost
    DashboardToolsSource.register(replacement, for: model)
    bar.runSelected()
    #expect(bar.isOpen && source.part == .agents && replacement.part == .agents && model.page == .overview)
}
