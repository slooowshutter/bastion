import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor @Test func a4545_receiptChecksTheReviewedRepositoryAndLaunchOnBothSidesOfTheRead() throws {
    let (window, dashboard) = try a959Window(A959States())
    defer { withExtendedLifetime(window) {} }
    let model = dashboard.model
    model.isFixture = true
    model.registeredApp = { nil }
    let source = A1802Hosts()
    let host = try #require(window.work.hosts().first)
    let id = host.chip.id
    source.chips = [host.chip]
    source.ready = [id]
    var original = host.work
    original.projects[0].originURL = "https://example.test/original"
    original.agents = [.with { $0.agentID = "claude"; $0.kind = .claude; $0.name = "Claude" }]
    source.works[id] = original
    DashboardCommands.register(source.commands, for: model)
    model.page = .ideas
    model.refresh()
    window.root.layoutSubtreeIfNeeded()
    let ideas = DashboardIdeas.of(model)
    let asks = DashboardAsks.of(model)
    asks.defaults = MemoryDefaults()
    ideas.refresh(again: true)
    try source.answerLast(id, a1802Ideas([a1802Idea("garden", "Garden", minutesAgo: 1)]), isListIdeasA1802)
    let item = try #require(ideas.frontItem)
    var opened: [String] = []
    model.openChat = { opened.append($0.id) }
    func start() throws -> BNAsk {
        source.works[id] = original
        let draft = asks.draft(for: item)
        source.sent = []
        asks.start(draft)
        var ask = BNAsk.with {
            $0.askID = draft.askID
            $0.createdMs = 1
            $0.projectID = draft.projectID
            $0.agent = draft.agentID
            $0.sourceID = item.id.key.id
            $0.door = "idea"
            $0.state = "starting"
        }
        try source.answerLast(id, .success(.ask(ask))) { if case .startBuild = $0 { true } else { false } }
        #expect(source.sent.count == 1 && opened.isEmpty)
        ask.state = "started"
        ask.workspaceID = "w-alpha"
        ask.chatID = "c-wait"
        return ask
    }
    func answer(_ ask: BNAsk) throws {
        try source.answerLast(id, .success(.asks(.with { $0.asks = [ask] }))) {
            if case .listAsks = $0 { true } else { false }
        }
    }
    for held in [false, true] {
        for changeRepository in [false, true] {
            let ask = try start()
            let action = try #require(asks.receipt(for: item.id))
            if held { action.open() }
            if changeRepository {
                source.works[id]?.projects[0].originURL += "/replacement"
            } else {
                source.works[id]?.agents[0].command.append("--changed")
            }
            if held { try answer(ask) } else { action.open() }
            source.works[id] = original
            action.open()
            #expect(asks.receipt(for: item.id) == nil)
            #expect(source.sent.count == (held ? 2 : 1) && opened.isEmpty)
        }
    }

    let moved = try start()
    let index = try #require(original.workspaces.firstIndex { $0.workspaceID == moved.workspaceID })
    asks.receipt(for: item.id)?.open()
    source.works[id]?.workspaces[index].movedMs = 2
    try answer(moved)
    #expect(asks.receipt(for: item.id) == nil && opened.isEmpty)

    let ask = try start()
    source.works[id]?.chats.removeAll { $0.workspaceID == ask.workspaceID }
    let first = try #require(asks.receipt(for: item.id))
    first.open()
    try answer(ask)
    #expect(asks.receipt(for: item.id)?.message?.contains("Open chat again") == true)
    source.works[id] = original
    first.open()
    #expect(source.sent.count == 2 && opened.isEmpty)
    var different = ask
    different.chatID = "c-ask"
    asks.receipt(for: item.id)?.open()
    try answer(different)
    #expect(source.sent.count == 3 && opened.isEmpty)
    asks.receipt(for: item.id)?.open()
    try answer(ask)
    #expect(source.sent.count == 4 && opened == ["c-wait"])
    asks.openAsks()
    #expect(model.page == .asks)
}
