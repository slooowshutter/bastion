import Foundation
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a3977_confirmationAndWatchedRetryShareTheDrawerGenerationAndExpireTogether() async throws {
    var snapshot = phoneSnapshot(chatState: .exited, lastSeq: 1)
    snapshot.projects[0].kind = .git
    snapshot.workspaces[0].createdMs = 1
    snapshot.agents = AgentSamples.agents
    snapshot.chats[0].createdMs = 2
    snapshot.chats[0].agent = "claude"
    snapshot.chats[0].queued = 1
    let chat = snapshot.chats[0]
    var reset = phoneSession(chat: chat.chatID, seq: chat.lastSeq)
    reset.chat = chat
    reset.queue = [.with { $0.promptID = "original" }]
    let setup = try await A710Setup.make(session: reset, bundle: nil, inFront: true, start: false)
    defer { Task { await setup.end() } }
    await setup.host.set(snapshot: snapshot)
    let model = setup.model
    let record = setup.record.id
    model.start()
    model.setActive(true, chatID: nil)
    await phoneEventually("Current record") { model.hosts.first?.work.chats.first == chat && model.hosts.first?.catchingUp == false }
    let source = try #require(PhoneDrawerGroups.live(model).first)
    let generation = try #require(model.modelListsConnection[record])
    #expect(source.recordGeneration == generation)
    model.watchChat(chat.chatID, on: record)
    await phoneEventually("Observed session") { !model.chatCatchingUp && model.chat?.state.lastSeq == 1 }
    var failure = BNAgentEvent()
    failure.seq = 2
    failure.notice.level = .error
    failure.notice.action = "retry"
    failure.notice.text = "Start failed"
    try await setup.host.pushSessionEvent(failure, chat: chat.chatID)
    await phoneEventually("Published failure") { model.chat?.state.lastSeq == 2 }
    let retry = try #require(model.watchedRetry())
    #expect(retry.source == source && retry.generation == generation)
    let controls = PhoneAgentControls(model)
    let rows = PhoneRoot.drawerRows(hosts: model.hosts, facts: [:], now: .now)
    let row = try #require(rows.first)
    let home = PhoneHomeValues.of(rows: rows, needsYou: 0, machines: [])
    let agent = try #require(controls.details(in: home).agents(row).first)
    let action = try #require(controls.action(agent))
    #expect(action.turn.source == source && action.turn.retry == retry)
    let confirmation = await controls.prepare(action.turn, item: action.item)
    let confirmed = try #require(confirmation)
    model.unwatchChat()
    #expect(controls.action(agent)?.turn == action.turn)
    model.modelListsConnection[record] = generation + 1
    #expect(controls.action(agent) == nil)
    #expect(controls.details(in: home).current(agent.target) == nil)
    #expect(!(await controls.perform(confirmed, item: action.item)))
    let sent = await setup.host.commands.filter {
        switch $0 {
        case .checkedChatAction, .retryChat: true
        default: false
        }
    }
    #expect(sent.isEmpty)
}
