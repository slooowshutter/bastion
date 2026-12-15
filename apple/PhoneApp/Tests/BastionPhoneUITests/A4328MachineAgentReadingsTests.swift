import Foundation
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a4328_machineReadingsFollowTheVerifiedAgentWithoutChangingInspection() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
    defer { Task { await setup.end() } }
    let model = setup.model
    let id = setup.record.id
    var snapshot = phoneSnapshot(chatState: .running, lastSeq: 1)
    snapshot.projects[0].kind = .git
    snapshot.projects[0].createdMs = 1_000
    snapshot.workspaces[0].createdMs = 2_000
    snapshot.agents = AgentSamples.agents
    var chat = snapshot.chats[0]
    chat.agent = "claude"
    chat.model = "lead"
    chat.createdMs = 3_000
    chat.turnStartedMs = 4_000
    chat.activeMs = 6_000
    var waiting = chat
    waiting.chatID = "waiting"
    waiting.state = .requiresAction
    waiting.pendingApprovals = 1
    snapshot.chats = [chat, waiting]
    await setup.host.set(snapshot: snapshot)
    model.start()
    model.setActive(true, chatID: nil)
    await phoneEventually("Current machine") {
        model.agentSource(on: id) != nil && model.hosts.first?.work.chats.count == 2
    }

    let watches = await setup.host.subscribes
    let controls = PhoneAgentControls(model)
    let store = PhoneMachineHealth.live(model)
    let machines = PhoneRoot.workspacesValues(hosts: model.hosts, facts: [:], notificationsOff: false, now: Date()).machines
    let mac = try #require(machines.first)
    let selection = try #require(PhoneMachineDetails.Selection(mac, store: store))
    func current() -> PhoneMachineDetails? { PhoneMachineDetails(mac, selection: selection, store: store, controls: controls) }
    let original = try #require(current())
    let running = try #require(original.activity.first { $0.id == chat.chatID })
    let target = try #require(running.target)
    let approval = try #require(original.activity.first { $0.id == waiting.chatID })
    let other = try #require(approval.target)
    let local = Date(timeIntervalSince1970: 4 - model.hostClock(of: id).offset)
    #expect(original.readings[target]?.turnStarted == local)
    #expect(original.readings[target]?.model == nil)
    #expect(approval.state == .needsYou && original.readings[other] == nil)

    let list = BNModelList.with { $0.models = [.with { $0.id = "lead"; $0.name = "Summit" }] }
    model.modelLists.remember(list, host: id, agent: chat.agent)
    let named = try #require(current())
    #expect(named.activity == original.activity)
    #expect(named.readings[target]?.model == "Summit")
    #expect(named.readings[other]?.model == "Summit" && named.readings[other]?.turnStarted == nil)
    model.modelLists.markStale(host: id)
    #expect(current()?.readings[target]?.model == nil)
    var ambiguous = list
    ambiguous.models += list.models
    model.modelLists.remember(ambiguous, host: id, agent: chat.agent)
    #expect(current()?.readings[target]?.model == nil)

    chat.clearTurnStartedMs()
    try await setup.host.pushHostEvent(.with { $0.chatUpserted = chat })
    await phoneEventually("The clock disappears without replacing the inspection target") {
        guard let latest = current() else { return false }
        return latest.activity.contains(running) && latest.readings[target] == nil
    }
    #expect(await setup.host.subscribes == watches)
    #expect(model.chat == nil && model.terminal == nil)
    model.modelListsConnection[id, default: 0] += 1
    #expect(current() == nil)
}
