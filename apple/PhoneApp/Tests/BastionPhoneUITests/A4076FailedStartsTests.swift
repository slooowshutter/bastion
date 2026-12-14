import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a4076_homeCanInspectAndConfirmOneVerifiedFailedStart() async throws {
    var state = phoneSnapshot(chatState: .exited, lastSeq: 1)
    state.projects[0].kind = .git
    state.workspaces[0].createdMs = 1
    state.agents = AgentSamples.agents
    state.chats[0].agent = "claude"
    state.chats[0].createdMs = 2
    state.chats[0].queued = 1
    let chat = state.chats[0]
    var reset = phoneSession(chat: chat.chatID, seq: chat.lastSeq)
    reset.chat = chat
    reset.queue = [.with { $0.promptID = "waiting" }]
    let setup = try await A710Setup.make(session: reset, bundle: nil, inFront: true, start: false)
    defer { Task { await setup.end() } }
    await setup.host.set(snapshot: state)
    let model = setup.model
    let record = setup.record.id
    model.start()
    model.setActive(true, chatID: nil)
    await phoneEventually("Current record") { model.hosts.first?.work.chats.first == chat && model.hosts.first?.catchingUp == false }
    let controls = PhoneAgentControls(model)
    let rows = PhoneRoot.drawerRows(hosts: model.hosts, facts: [:], now: .now)
    let home = PhoneHomeValues.of(rows: rows, needsYou: 0, machines: [])
    @MainActor func starts(available: Bool = true) -> [PhoneHomeFailedStart] {
        PhoneHomeFailedStart.visible(in: home, details: controls.details(in: home), controls: controls, available: available)
    }
    #expect(starts().isEmpty)
    model.watchChat(chat.chatID, on: record)
    await phoneEventually("Connected to the chat") { !model.chatCatchingUp && model.chat?.state.lastSeq == 1 }
    var event = BNAgentEvent()
    event.seq = 2
    event.notice.level = .error
    event.notice.action = "retry"
    event.notice.text = "Start failed"
    try await setup.host.pushSessionEvent(event, chat: chat.chatID)
    await phoneEventually("The queued message did not start") { model.watchedRetry() != nil }
    model.unwatchChat()
    #expect(starts(available: false).isEmpty)
    let visible = starts()
    #expect(visible.count == 1)
    let entry = try #require(visible.first)
    #expect(entry.id.start != nil && entry.id.id.recordID == record)
    let before = await setup.host.commands.count
    var inspected: PhoneAgentDetails.Target?
    let screen = PhoneHomeFailedStarts(starts: visible, controls: controls) { inspected = $0.target }
        .environment(\.scenePhase, .active)
    let (window, root) = PhoneSnapshot.laidOutView(of: screen, dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    let open = try #require(a3012Nodes(root).first { $0.id == "home.failedStart.open" })
    #expect(inspected == nil)
    #expect(open.press())
    #expect(inspected == entry.id)
    #expect(await setup.host.commands.count == before)
    let prompt = await controls.prepare(entry.turn, item: entry.item)
    let retry = try #require(prompt)
    #expect(await controls.perform(retry, item: entry.item))
    #expect(!(await controls.perform(retry, item: entry.item)))
    let sent = await setup.host.commands.compactMap { command -> BNCheckedChatAction? in
        if case .checkedChatAction(let action) = command { return action }
        return nil
    }
    #expect(sent == [entry.turn.request])
    model.modelListsConnection[record] = entry.turn.generation + 1
    #expect(starts().isEmpty)
}
