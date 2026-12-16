import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI
#if os(macOS)
import AppKit
#endif

private func snapshot4335() -> BNHostSnapshot {
    var sample = phoneSnapshot(workspace: BastionID.make(), chat: BastionID.make(), lastSeq: 2)
    sample.agents = AgentSamples.agents
    sample.projects[0].kind = .git
    sample.projects[0].createdMs = 1
    sample.workspaces[0].createdMs = 2
    var lead = sample.chats[0]
    lead.title = "Prepare the release"
    lead.agent = "claude"
    lead.model = "current"
    lead.createdMs = 3
    lead.activeMs = 200
    var child = lead
    child.chatID = BastionID.make()
    child.title = "Review the copy"
    child.parentChatID = lead.chatID
    child.state = .running
    lead.lastTurn = .with { $0.seq = 2; $0.status = .failed; $0.completedMs = 200 }
    lead.failureSetAside = false
    sample.chats = [lead, child]
    return sample
}

@MainActor private func machine4335(_ snapshot: BNHostSnapshot) async throws -> A710Setup {
    let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
    await setup.host.set(snapshot: snapshot)
    setup.model.start()
    setup.model.setActive(true, chatID: nil)
    await phoneEventually("Current machine") { setup.model.agentSource(on: setup.record.id) != nil }
    return setup
}

@MainActor @Test func a4335_parentAndFailureUseTheExactSessionAndOutcome() async throws {
    let snapshot = snapshot4335()
    let setup = try await machine4335(snapshot)
    defer { Task { await setup.end() } }
    let model = setup.model
    let controls = PhoneAgentControls(model)
    let health = PhoneMachineHealth.live(model)
    let watches = await setup.host.subscribes
    let rows = PhoneRoot.workspacesValues(hosts: model.hosts, facts: [:], notificationsOff: false, now: Date()).machines
    let mac = try #require(rows.first)
    let selection = try #require(PhoneMachineDetails.Selection(mac, store: health))
    func current() -> PhoneMachineDetails? { PhoneMachineDetails(mac, selection: selection, store: health, controls: controls) }
    var lead = snapshot.chats[0]
    let child = snapshot.chats[1]
    var details = try #require(current())
    let failure = try #require(details.activity.first { $0.id == lead.chatID })
    let target = try #require(failure.target)
    let running = try #require(details.activity.first { $0.id == child.chatID })
    #expect(running.target?.parent == target.chat && running.title.contains("Started by " + lead.title))
    #expect(failure.state == .failed && failure.failure == lead.lastTurn)
    #expect(controls.details(in: details.home).current(target)?.lastTurn == lead.lastTurn)
    #expect(health.detailsLink(mac)?.cardAgents?.line == "1 agent at work")
    #if os(macOS)
    var selected: PhoneMachineDetails.Activity?
    details.inspect = { selected = $0 }
    let (window, root) = PhoneSnapshot.laidOutView(of: details.frame(width: 320), dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    let nodes = a3012Nodes(root)
    let prefix = "machines.details." + mac.id + ".chat."
    let button = try #require(nodes.first { $0.id == prefix + lead.chatID })
    #expect(button.object.accessibilityLabel?()?.contains("Failed") == true)
    #expect(button.press() && selected == failure)
    let childButton = try #require(nodes.first { $0.id == prefix + child.chatID })
    #expect(childButton.object.accessibilityLabel?()?.contains(lead.title) == true)
    #endif

    model.modelLists.remember(.with { $0.models = [.with { $0.id = "current"; $0.name = "Summit" }] }, host: mac.id, agent: lead.agent)
    let updated = try #require(current())
    #expect(updated.activity == details.activity)
    #expect(updated.readings[target]?.model == "Summit" && updated.readings[target]?.turnStarted == nil)

    func publish(_ chat: BNChat) async throws {
        try await setup.host.pushHostEvent(.with { $0.chatUpserted = chat })
        await phoneEventually("Revised session") { model.hosts.first?.work.chats.contains(chat) == true }
    }
    lead.lastSeq = 4
    lead.lastTurn.seq = 4
    try await publish(lead)
    let replacement = try #require(current()?.activity.first { $0.id == lead.chatID })
    #expect(replacement.target == target && replacement != failure && replacement.failure == lead.lastTurn)
    lead.failureSetAside = true
    try await publish(lead)
    #expect(current()?.activity == [running])
    lead.clearFailureSetAside()
    lead.lastTurn.status = .interrupted
    try await publish(lead)
    #expect(current()?.activity == [running])
    lead.clearLastTurn()
    lead.nativeSessionID = "replacement"
    try await publish(lead)
    let latest = try #require(current())
    #expect(latest.activity.map(\.id) == [child.chatID])
    #expect(!latest.activity.contains(running) && latest.activity.first?.target?.parent?.native == lead.nativeSessionID)
    #expect(await setup.host.subscribes == watches)
    #expect(await setup.host.commands.allSatisfy { if case .setPresence = $0 { true } else { false } })
    #expect(model.chat == nil && model.terminal == nil)
}

@MainActor @Test func a4335_otherMacAndMovingWorkspaceLeaveOnlyTheWorkingLabel() async throws {
    let sample = snapshot4335()
    let setup = try await machine4335(sample)
    defer { Task { await setup.end() } }
    let other = try await machine4335(sample)
    defer { Task { await other.end() } }
    let model = setup.model
    let store = PhoneMachineHealth.live(model)
    let macs = PhoneRoot.workspacesValues(hosts: model.hosts, facts: [:], notificationsOff: false, now: Date()).machines
    let mac = try #require(macs.first)
    let selection = try #require(PhoneMachineDetails.Selection(mac, store: store))
    func fallback(_ owner: PhoneModel) throws {
        let details = try #require(PhoneMachineDetails(mac, selection: selection, store: store, controls: PhoneAgentControls(owner)))
        #expect(details.activity.count == 1)
        let child = try #require(details.activity.first)
        #expect(child.id == sample.chats[1].chatID && child.target == nil && child.state == .working)
        #expect(!child.title.contains(sample.chats[0].title))
    }
    try fallback(other.model)
    var space = sample.workspaces[0]
    space.moveID = BastionID.make()
    try await setup.host.pushHostEvent(.with { $0.workspaceUpserted = space })
    await phoneEventually("Move in progress") { model.hosts.first?.work.workspaces.first == space }
    try fallback(model)
}
