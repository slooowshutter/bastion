import Foundation
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@MainActor
private func a3896_list(_ asks: [BNAsk], on host: A1803Host, store: XStore) async {
    host.answer = { _ in .asks(.with { $0.asks = asks }) }
    await store.refreshAsks()
}

@MainActor @Test(arguments: ["ask", "version", "owner", "connection", "project", "workspace", "chat"])
func a3896_startedAskUsesItsRecordedTabAndRejectsAReplacement(_ change: String) async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
    defer { Task { await setup.end() } }
    let model = setup.model
    let record = setup.record.id
    let workspace = BastionID.make()
    let selected = BastionID.make()
    var snapshot = phoneSnapshot(workspace: workspace, chat: selected)
    snapshot.projects[0].kind = .git
    snapshot.projects[0].createdMs = 1
    snapshot.workspaces[0].createdMs = 2
    snapshot.chats[0].agent = "claude"
    snapshot.chats[0].createdMs = 3
    snapshot.chats[0].activeMs = 8
    var started = snapshot.chats[0]
    started.chatID = BastionID.make()
    started.title = "League rules"
    started.createdMs = 4
    started.activeMs = 5
    snapshot.chats.append(started)
    await setup.host.set(snapshot: snapshot)
    var reset = phoneSession(chat: selected)
    reset.chat = snapshot.chats[0]
    await setup.host.set(session: reset, for: selected)
    model.start()
    model.setActive(true, chatID: nil)
    await phoneEventually("Both tabs") { model.hosts.first?.work.chats.count == 2 && model.hosts.first?.catchingUp == false }
    model.watchChat(selected, on: record)
    await phoneEventually("A different tab is active") { model.chat?.chatID == selected && !model.chatCatchingUp }

    let host = A1803Host()
    let store = a1803_store(host)
    store.selectHost(record)
    var ask = BNAsk()
    ask.askID = BastionID.make()
    ask.state = "started"
    ask.agent = started.agent
    ask.workspaceID = workspace
    ask.projectID = snapshot.projects[0].projectID
    ask.chatID = started.chatID
    await a3896_list([ask], on: host, store: store)
    let target = try #require(PhoneAskTarget(model, store: store))
    let rows = PhoneRoot.drawerRows(hosts: model.hosts, facts: model.chatFacts, now: Date())
    let choice = try #require(target.selection(ask.askID, rows: rows, model: model, store: store))
    #expect(choice.chatID == started.chatID && choice.row.recordID == record)
    #expect(choice.row.workspace.id == workspace && choice.row.chats.first?.id == selected)
    #expect(model.chat?.chatID == selected && host.names == ["list_asks"])
    switch change {
    case "ask":
        ask.chatID = selected
        await a3896_list([ask], on: host, store: store)
    case "version":
        store.connected()
    case "owner":
        store.selectHost(nil)
        store.selectHost(record)
        await a3896_list([ask], on: host, store: store)
    case "connection":
        model.modelListsConnection[record, default: 0] += 1
    case "project":
        var changed = snapshot.projects[0]
        changed.createdMs += 1
        try await setup.host.pushHostEvent(.with { $0.projectUpserted = changed })
        await phoneEventually("Recreated project") { model.hosts.first?.work.projects.first == changed }
    case "workspace":
        var changed = snapshot.workspaces[0]
        changed.branch += "-other"
        try await setup.host.pushHostEvent(.with { $0.workspaceUpserted = changed })
        await phoneEventually("Changed branch") { model.hosts.first?.work.workspaces.first == changed }
    default:
        started.createdMs += 1
        try await setup.host.pushHostEvent(.with { $0.chatUpserted = started })
        await phoneEventually("Recreated chat") { model.hosts.first?.work.chats.contains(started) == true }
    }
    #expect(target.selection(ask.askID, rows: rows, model: model, store: store) == nil)
    #expect(model.chat?.chatID == selected)
    #expect(host.names.allSatisfy { $0 == "list_asks" })
}

@MainActor @Test func a3896_onlyAnEmptyChatIDCanFallBackToASingleChat() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
    defer { Task { await setup.end() } }
    let model = setup.model
    var snapshot = phoneSnapshot(workspace: BastionID.make(), chat: BastionID.make())
    snapshot.projects[0].kind = .git
    await setup.host.set(snapshot: snapshot)
    model.start()
    model.setActive(true, chatID: nil)
    await phoneEventually("One tab") { model.hosts.first?.work.chats.count == 1 && model.hosts.first?.catchingUp == false }

    let host = A1803Host()
    let store = a1803_store(host)
    store.selectHost(setup.record.id)
    var ask = BNAsk()
    ask.askID = BastionID.make()
    ask.state = "started"
    ask.workspaceID = snapshot.workspaces[0].workspaceID
    ask.projectID = snapshot.projects[0].projectID
    func resolve(_ asks: [BNAsk]) async throws -> String? {
        await a3896_list(asks, on: host, store: store)
        let target = try #require(PhoneAskTarget(model, store: store))
        let rows = PhoneRoot.drawerRows(hosts: model.hosts, facts: model.chatFacts, now: Date())
        return target.selection(ask.askID, rows: rows, model: model, store: store)?.chatID
    }
    #expect(try await resolve([ask]) == snapshot.chats[0].chatID)
    #expect(try await resolve([ask, ask]) == nil)
    var wrong = ask
    wrong.chatID = BastionID.make()
    #expect(try await resolve([wrong]) == nil)
    wrong = ask
    wrong.state = "starting"
    #expect(try await resolve([wrong]) == nil)
    wrong = ask
    wrong.projectID = BastionID.make()
    #expect(try await resolve([wrong]) == nil)
    var sibling = snapshot.chats[0]
    sibling.chatID = BastionID.make()
    try await setup.host.pushHostEvent(.with { $0.chatUpserted = sibling })
    await phoneEventually("A second tab") { model.hosts.first?.work.chats.count == 2 }
    #expect(try await resolve([ask]) == nil)
    #expect(model.chat == nil && host.names.allSatisfy { $0 == "list_asks" })
}
