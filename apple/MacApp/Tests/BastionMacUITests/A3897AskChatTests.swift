import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor @Test func a3897_asksOpensItsExactChatAndDropsAnOldActionAfterARefreshOrHostChange() throws {
    let (window, dashboard) = try a959Window(A959States())
    let model = dashboard.model
    model.isFixture = true
    model.registeredApp = { nil }
    let source = A1802Hosts()
    let hosts = window.work.hosts()
    let host = try #require(hosts.first)
    source.chips = [host.chip]
    source.ready = [host.chip.id]
    source.works[host.chip.id] = host.work
    DashboardCommands.register(source.commands, for: model)
    model.page = .asks
    model.refresh()
    window.root.layoutSubtreeIfNeeded()
    let asks = DashboardAsks.of(model)
    let request = BNAsk.with {
        $0.askID = "started"
        $0.projectID = "p-app"
        $0.workspaceID = "w-alpha"
        $0.chatID = "c-wait"
        $0.state = "started"
    }
    func load(_ records: [BNAsk]) throws {
        asks.refresh(again: true)
        var list = BNAsks()
        list.asks = records
        try source.answerLast(host.chip.id, .success(.asks(list))) { if case .listAsks = $0 { true } else { false } }
    }
    try load([request])
    let row = try #require(asks.rows.first)
    guard case .workspace(_, _, let chat?) = asks.became(row) else {
        Issue.record("The started ask should offer its chat")
        return
    }
    #expect(chat.id == request.chatID)
    let open = try #require(asks.openAction(for: row, chat: chat))
    var opened: [String] = []
    model.openChat = { opened.append($0.id) }
    open()
    #expect(opened == ["c-wait"])
    source.ready = []
    open()
    source.ready = [host.chip.id]
    var another = host.work
    another.workspaces.append(a959Workspace("w-alpha", "Duplicate"))
    source.works[host.chip.id] = another
    open()
    source.works[host.chip.id] = host.work
    model.page = .ideas
    open()
    model.page = .asks
    try load([request])
    open()
    #expect(opened == ["c-wait"])

    for kind in ["project", "workspace", "chat", "state"] {
        var changed = request
        switch kind {
        case "project": changed.projectID = "other"
        case "workspace": changed.workspaceID = "w-beta"
        case "chat": changed.chatID = "c-engine"
        default: changed.state = "unknown"
        }
        try load([changed])
        let updated = try #require(asks.rows.first)
        if case .workspace(_, _, let destination) = asks.became(updated) { #expect(destination == nil) }
        #expect(asks.openAction(for: row, chat: chat) == nil)
    }
}
