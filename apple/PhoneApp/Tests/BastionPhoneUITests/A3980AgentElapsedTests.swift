import Foundation
import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@Test func a3980_onlyAPositiveVerifiedMacClockConvertsTurnTimeToPhoneTime() throws {
    let local = Date(timeIntervalSince1970: 100)
    let home = try #require(PhoneModel.HostClock.verified("home", hostTimeMs: 125_000, now: local))
    let work = try #require(PhoneModel.HostClock.verified("work", hostTimeMs: 110_000, now: local))
    #expect(PhoneModel.HostClock.verified("unknown", hostTimeMs: 0, now: local) == nil)
    #expect(PhoneModel.HostClock.verified("invalid", hostTimeMs: .max, now: local) == nil)
    var chat = phoneSnapshot(chatState: .running, lastSeq: 1).chats[0]
    chat.createdMs = 1000
    chat.activeMs = 105_000
    chat.turnStartedMs = 102_000
    let first = PhoneModel.TurnClock(host: home, watched: nil)
    let second = PhoneModel.TurnClock(host: work, watched: "another")
    #expect(first.start(chat, at: local) == Date(timeIntervalSince1970: 77))
    #expect(second.start(chat, at: local) == Date(timeIntervalSince1970: 92))
    var visible = PhoneModel.TurnClock(host: home, watched: chat.chatID)
    #expect(visible.start(chat, at: local) == nil)
    visible.current = (chat, chat.lastSeq)
    #expect(visible.start(chat, at: local) == first.start(chat, at: local))
    chat.lastSeq += 1
    #expect(visible.start(chat, at: local) == nil)
    chat.pendingApprovals = 1
    #expect(first.start(chat, at: local) == nil)
    chat.pendingApprovals = 0
    chat.clearTurnStartedMs()
    #expect(first.start(chat, at: local) == nil)
}

@MainActor @Test func a3980_theClockFollowsTheSelectedTurnWithoutChangingTheVisitOrMakingRequests() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
    defer { Task { await setup.end() } }
    let model = setup.model
    let controls = PhoneAgentControls(model)
    let id = setup.record.id
    var snapshot = phoneSnapshot(chatState: .running, lastSeq: 1)
    snapshot.projects[0].kind = .git
    snapshot.projects[0].createdMs = 1000
    snapshot.workspaces[0].createdMs = 2000
    snapshot.agents = AgentSamples.agents
    snapshot.chats[0].createdMs = 3000
    snapshot.chats[0].agent = "claude"
    snapshot.chats[0].activeMs = 6000
    snapshot.chats[0].turnStartedMs = 4000
    let chat = snapshot.chats[0]
    var reset = phoneSession(chat: chat.chatID, seq: chat.lastSeq)
    reset.chat = chat
    reset.chat.state = .idle
    await setup.host.set(snapshot: snapshot)
    await setup.host.set(session: reset, for: chat.chatID)
    model.start()
    model.setActive(true, chatID: nil)
    await phoneEventually("Connected") { model.hosts.first?.work.chats.first == chat && model.hosts.first?.catchingUp == false }
    let watches = await setup.host.subscribes
    let rows = PhoneRoot.drawerRows(hosts: model.hosts, facts: [:], now: Date())
    let row = try #require(rows.first)
    let home = PhoneHomeValues.of(rows: rows, needsYou: 0, machines: [])
    let agent = try #require(controls.details(in: home).agents(row).first)
    let target = agent.target
    let offset = model.hostClock(of: id).offset
    #expect(agent.turnStarted == Date(timeIntervalSince1970: 4 - offset))
    let action = try #require(controls.action(agent))
    let prepared = await controls.prepare(action.turn, item: action.item)
    let confirmation = try #require(prepared)
    func current() -> PhoneAgentDetails.Agent? { controls.details(in: home).current(target) }
    #if os(macOS)
    // The Mac's offscreen List can leave its rows unrealized. Test the live
    // row directly here. The iPhone test follows inspect.elapsed in the List.
    let detail = PhoneAgentElapsed(start: try #require(agent.turnStarted)).frame(width: 320)
    let (window, view) = PhoneSnapshot.laidOutView(of: detail, dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    let value = NSSelectorFromString("accessibilityValue")
    let labels: [String] = a3012Nodes(view).compactMap { item in
        if let label = item.object.accessibilityLabel?(), !label.isEmpty { return label }
        guard let object = item.object as? NSObject, object.responds(to: value) else { return nil }
        return object.perform(value)?.takeUnretainedValue() as? String
    }
    #expect(labels.contains { $0.contains("Current turn") && $0.contains("Includes waits") })
    #endif
    var updated = chat
    updated.turnStartedMs = 5000
    try await setup.host.pushHostEvent(.with { $0.chatUpserted = updated })
    await phoneEventually("The selected visit shows the new start") {
        current()?.turnStarted == Date(timeIntervalSince1970: 5 - offset)
    }
    #expect(!(await controls.stop(confirmation, item: action.item)))
    #expect(await setup.host.subscribes == watches)
    #expect(model.chat == nil)
    model.watchChat(chat.chatID, on: id)
    await phoneEventually("The foreground transcript disagrees") {
        model.chat?.state.sessionState == .idle && !model.chatCatchingUp
    }
    #expect(current() != nil && current()?.turnStarted == nil)
    model.unwatchChat()
    #expect(current()?.turnStarted != nil)
    updated.state = .idle
    try await setup.host.pushHostEvent(.with { $0.chatUpserted = updated })
    await phoneEventually("No elapsed label after the turn") { current()?.state == "Idle" && current()?.turnStarted == nil }
    model.modelListsConnection[id, default: 0] += 1
    #expect(current() == nil)
    let commands = await setup.host.commands.filter {
        switch $0 {
        case .checkedChatAction, .readChatPreview, .readEvents: true
        default: false
        }
    }
    #expect(commands.isEmpty)
}
