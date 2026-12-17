import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

#if os(macOS)
import AppKit

private struct A4525Dialer: TransportDialer {
    let host: PhoneTestHost
    let endpoint: URL?
    let held: A707HeldResults

    func dial() async throws -> any Transport {
        let wire = PhoneTestWire()
        let inner = PhoneTestTransport(host: host, dial: await host.accept(wire), wire: wire)
        return Link(inner: inner, held: held)
    }

    struct Link: Transport {
        let inner: PhoneTestTransport
        let held: A707HeldResults

        func send(_ frame: Data) async throws {
            guard case .message(let message) = try FrameCodec.decodeFromClient(frame),
                  case .command(let command)? = message.body, case .readChatPreview(let request)? = command.body
            else { return try await inner.send(frame) }
            let answer = try await inner.host.answer(inner.dial, message)
            guard var reply = answer.frames.first else { throw PhoneTestFailure("Missing preview result") }
            reply.commandResult.chatPreview.target = request
            reply.commandResult.chatPreview.replySeq = request.throughSeq
            reply.commandResult.chatPreview.line = "Review complete"
            await held.watch(command.commandID)
            guard await held.keep(try FrameCodec.encode(reply), from: inner.wire) else {
                throw PhoneTestFailure("Preview arrived before release")
            }
        }

        func receive() async throws -> Data? { try await inner.receive() }
        func close() async { await inner.close() }
    }
}

@MainActor @Observable private final class A4525Route {
    var visible = true
    var opened: [String] = []
}

@MainActor @Test func a4525_onlyTheDisplayedContinueChatCanReadAndRetainAPrivateReply() async throws {
    let folder = try PhoneTempFolder().make()
    let host = PhoneTestHost()
    let held = A707HeldResults()
    let keys = MemoryDeviceKeys()
    let record = try await pairedRecord(host: host, keys: keys)
    try folder.records.save([record])
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(),
        colorFor: { _ in record.colorHex }, build: "test",
        makeDialer: { A4525Dialer(host: host, endpoint: $0, held: held) }, hasTailnet: { true }, timing: phoneTestTiming)
    defer { Task { await model.stop(); folder.remove() } }
    let workspace = BastionID.make()
    let watched = BastionID.make()
    var snapshot = phoneSnapshot(workspace: workspace, chat: watched, lastSeq: 1)
    snapshot.projects[0].kind = .git
    snapshot.projects[0].organizationID = BastionID.make()
    snapshot.projects[0].createdMs = 1
    snapshot.workspaces[0].createdMs = 2
    snapshot.agents = AgentSamples.agents.filter { $0.agentID == "claude" }
    snapshot.chats[0].agent = "claude"
    snapshot.chats[0].createdMs = 3
    snapshot.chats[0].activeMs = 4
    var chat = snapshot.chats[0]
    chat.chatID = BastionID.make()
    chat.title = "Activity chart"
    chat.createdMs = 5
    chat.activeMs = 6
    chat.lastSeq = 9
    snapshot.chats.append(chat)
    var reset = phoneSession(chat: watched, seq: 1)
    reset.chat = snapshot.chats[0]
    await host.set(snapshot: snapshot)
    await host.set(session: reset, for: watched)
    model.start()
    model.setActive(true, chatID: nil)
    await phoneEventually("Both chats") { model.hosts.first?.work.chats.count == 2 }
    model.watchChat(watched, on: record.id)
    await phoneEventually("One foreground watch") { model.chat?.chatID == watched && !model.chatCatchingUp }
    let subscriptions = await host.subscribes
    let facts = model.chatFacts
    let controls = PhoneAgentControls(model)
    let rows = PhoneRoot.drawerRows(hosts: model.hosts, facts: facts, now: Date())
    let machines = PhoneRoot.workspacesValues(hosts: model.hosts, facts: facts, notificationsOff: false, now: Date()).machines
    var home = PhoneHomeValues.of(rows: rows, needsYou: 0, machines: machines)
    home.organizations = PhoneHomeOrganizations(model.hosts, rows: rows)
    let route = A4525Route()
    let scope = PhoneHomeReply(home: home, owners: PhoneDrawerGroups.live(model), model: model,
                               controls: controls, interacted: {}, visible: { route.visible })
    let cards = home.continuations(at: Date())
    let card = try #require(cards.first)
    #expect(card.chat.id == chat.chatID)
    let choice = try #require(scope.choices(cards)[card.id])
    let foreground = try #require(card.row.chats.first { $0.id == watched })
    #expect(scope.choices([.init(row: card.row, chat: foreground, touched: foreground.activeMs)]).isEmpty)
    var duplicate = card.row
    duplicate.chats.append(card.chat)
    #expect(scope.choices([.init(row: duplicate, chat: card.chat, touched: card.touched)]).isEmpty)

    let screen = PhoneHomeContinue(cards: cards, now: Date(), shown: true, replies: scope) { _, id in
        if let id { route.opened.append(id) }
        return true
    }.environment(\.scenePhase, .active).frame(width: 320)
    let (window, root) = PhoneSnapshot.laidOutView(of: screen, dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    func node(_ identifier: String) -> A3012Node? {
        root.layoutSubtreeIfNeeded()
        return a3012Nodes(root).first { $0.id == identifier }
    }
    func requests() async -> [BNReadChatPreview] {
        await host.commands.compactMap { if case .readChatPreview(let request) = $0 { request } else { nil } }
    }
    let button = "home.continue.preview." + card.id + "." + chat.chatID
    let line = "drawer.reply.line"
    let preview = try #require(node(button))
    #expect(preview.object.accessibilityLabel?()?.contains("Activity chart") == true)
    #expect(await requests().isEmpty)
    try #require(preview.press())
    await phoneEventually("Visible read held") { await held.count == 1 }
    try await held.releaseFirst()
    await phoneEventually("Private line") { node(line) != nil }
    #expect(node(button)?.object.accessibilityLabel?()?.contains("Hide preview") == true)
    try #require(node(button)?.press() == true)
    await phoneEventually("Manually hidden") { node(line) == nil }
    let retained = try #require(node(button))
    route.visible = false
    _ = retained.press()
    await phoneEventually("Covered") { node(button) == nil }
    route.visible = true
    await phoneEventually("Back on the same chat") { node(button) != nil }
    #expect(node(line) == nil)
    let request = try #require(BNChatPreview.request(for: chat))
    #expect(await requests() == [request])
    try #require(node(button)?.press() == true)
    await phoneEventually("A second explicit read") { await held.count == 1 }
    chat.pendingApprovals = 1
    chat.state = .requiresAction
    try await host.pushHostEvent(.with { $0.chatUpserted = chat })
    await phoneEventually("A pending approval removes the control") { node(button) == nil }
    try await held.releaseFirst()
    #expect(node(line) == nil && route.opened.isEmpty)
    #expect(model.chat?.chatID == watched && model.chatFacts[chat.chatID] == facts[chat.chatID])
    #expect(await host.subscribes == subscriptions)
    model.modelListsConnection[record.id, default: 0] += 1
    #expect(await choice.source.read(choice.target) { true } == nil)
    #expect(await requests() == [request, request])
    try #require(node("home.continue." + card.id + "." + card.chat.id)?.press() == true)
    #expect(route.opened == [chat.chatID])
}
#endif
