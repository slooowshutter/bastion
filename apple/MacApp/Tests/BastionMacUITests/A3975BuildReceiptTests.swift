import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor @Test func a3975_startDoesNotNavigateAndOnlyTheRequestedFreshChatOpens() throws {
    let (window, dashboard) = try a959Window(A959States())
    let model = dashboard.model
    model.isFixture = true
    model.registeredApp = { nil }
    let source = A1802Hosts()
    let host = try #require(window.work.hosts().first)
    let id = host.chip.id
    source.chips = [host.chip]
    source.ready = [id]
    source.works[id] = host.work
    DashboardCommands.register(source.commands, for: model)
    model.page = .ideas
    model.refresh()
    window.root.layoutSubtreeIfNeeded()
    let ideas = DashboardIdeas.of(model)
    let asks = DashboardAsks.of(model)
    asks.defaults = MemoryDefaults()
    ideas.refresh(again: true)
    try source.answerLast(id, a1802Ideas([a1802Idea("park", "Park", minutesAgo: 3)]), isListIdeasA1802)
    let item = try #require(ideas.frontItem)
    var draft = asks.draft(for: item)
    draft.projectID = "p-app"
    draft.agentID = "claude"
    var opened: [String] = []
    model.openChat = { opened.append($0.id) }
    source.sent = []
    asks.start(draft)
    var ask = BNAsk.with {
        $0.askID = draft.askID
        $0.projectID = draft.projectID
        $0.agent = draft.agentID
        $0.sourceID = item.id.key.id
        $0.door = "idea"
        $0.state = "starting"
        $0.createdMs = 100
    }
    #expect(asks.receipt(for: item.id) == nil)
    try source.answerLast(id, .success(.ask(ask))) { if case .startBuild = $0 { true } else { false } }
    #expect(opened.isEmpty && model.page == .ideas)
    func reads() -> Int {
        source.commands { if case .listAsks = $0 { true } else { nil } }.count
    }
    func open() throws {
        let action = try #require(asks.receipt(for: item.id))
        let count = reads()
        action.open()
        action.open()
        #expect(reads() == count + 1)
        #expect(asks.receipt(for: item.id)?.checking == true)
    }
    func answer(_ rows: [BNAsk]) throws {
        let list = BNAsks.with { $0.asks = rows }
        try source.answerLast(id, .success(.asks(list))) { if case .listAsks = $0 { true } else { false } }
    }
    #expect(reads() == 0)
    try open()
    try answer([ask])
    #expect(asks.receipt(for: item.id)?.message?.contains("Still starting") == true)
    ask.state = "started"
    ask.workspaceID = "w-alpha"
    ask.chatID = "c-wait"
    try open()
    try answer([ask, ask])
    try open()
    ideas.pick(item.id.key)
    try answer([ask])
    try open()
    source.ready = []
    try answer([ask])
    source.ready = [id]
    try open()
    asks.receipt(for: item.id)?.leave()
    try answer([ask])
    for key in [\BNAsk.agent, \.door, \.sourceID, \.askID, \.projectID, \.workspaceID, \.chatID, \.state] {
        var changed = ask
        changed[keyPath: key] = "changed"
        try open()
        try answer([changed])
    }
    #expect(opened.isEmpty)
    try open()
    try answer([ask])
    #expect(opened == ["c-wait"])
    asks.openAsks()
    #expect(model.page == .asks)
}
