import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a3974_activityFollowsTheExactSessionAndDropsStaleActionsWithoutMakingRequests() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
    defer { Task { await setup.end() } }
    let model = setup.model
    let controls = PhoneAgentControls(model)
    let store = PhoneMachineHealth.live(model)
    // A newly arriving approval has its own notification watch. Start with one already waiting.
    var snapshot = phoneSnapshot(chatState: .requiresAction)
    snapshot.projects[0].kind = .git
    snapshot.projects[0].createdMs = 1
    snapshot.workspaces[0].createdMs = 2
    snapshot.agents = AgentSamples.agents
    snapshot.chats[0].createdMs = 3
    snapshot.chats[0].agent = "claude"
    snapshot.chats[0].pendingApprovals = 1
    var other = snapshot.chats[0]
    other.chatID = "unverified"
    other.createdMs = 0
    snapshot.chats.append(other)
    await setup.host.set(snapshot: snapshot)
    model.start()
    model.setActive(true, chatID: nil)
    await phoneEventually("Current machine") { model.hosts.first?.work.chats.count == 2 && model.hosts.first?.catchingUp == false }
    let machines = PhoneRoot.workspacesValues(hosts: model.hosts, facts: [:], notificationsOff: false, now: Date()).machines
    let mac = try #require(machines.first)
    let selection = try #require(PhoneMachineDetails.Selection(mac, store: store))
    let watches = await setup.host.subscribes
    func current() -> PhoneMachineDetails? { PhoneMachineDetails(mac, selection: selection, store: store, controls: controls) }
    var details = try #require(current())
    let waiting = try #require(details.activity.first { $0.id == "chat-1" })
    let target = try #require(waiting.target)
    #expect(target.id.recordID == mac.id && target.id.chatID == waiting.id)
    #expect(controls.details(in: details.home).current(target)?.state == "Needs you")
    let unverified = try #require(details.activity.first { $0.id == other.chatID })
    #expect(unverified.target == nil)
    #if os(macOS)
    var pressed: PhoneMachineDetails.Activity?
    details.inspect = { pressed = $0 }
    let (window, view) = PhoneSnapshot.laidOutView(of: details.frame(width: 320), dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    let nodes = a3012Nodes(view)
    let prefix = "machines.details.\(mac.id).chat."
    let button = try #require(nodes.first { $0.id == prefix + waiting.id })
    let text = try #require(nodes.first { $0.id == prefix + unverified.id })
    #expect(!text.press())
    #expect(pressed == nil)
    #expect(button.press())
    #expect(pressed == waiting)
    #endif

    var changed = snapshot.chats[0]
    changed.state = .running
    changed.pendingApprovals = 0
    try await setup.host.pushHostEvent(.with { $0.chatUpserted = changed })
    await phoneEventually("A running chat replaces the waiting action") {
        current()?.activity.contains { $0.target == target && $0.state == .working } == true
    }
    #expect(current()?.activity.contains(waiting) == false)
    changed.nativeSessionID = "replacement"
    try await setup.host.pushHostEvent(.with { $0.chatUpserted = changed })
    await phoneEventually("Identity changed despite the same name") {
        current()?.activity.first(where: { $0.id == waiting.id })?.target?.chat.native == "replacement"
    }
    #expect(current()?.activity.contains(where: { $0.target == target }) == false)
    var moving = snapshot.workspaces[0]
    moving.moveID = BastionID.make()
    try await setup.host.pushHostEvent(.with { $0.workspaceUpserted = moving })
    await phoneEventually("Moving removes inspection") { current()?.activity.allSatisfy { $0.target == nil } == true }
    #expect(model.chat == nil && model.terminal == nil)
    #expect(await setup.host.subscribes == watches)
    #expect(await setup.answers().isEmpty)
    let calls = await setup.host.commands.filter {
        switch $0 {
        case .readMachineHealth, .readMachineFacts, .readMachineLoad, .checkedChatAction, .readChatPreview, .readEvents: true
        default: false
        }
    }
    #expect(calls.isEmpty)
    model.modelListsConnection[mac.id, default: 0] += 1
    #expect(current() == nil)
}

#if DEBUG || targetEnvironment(simulator)
@MainActor @Test func a3974_identicalChatNamesAndIDsStayOnTheSelectedMac() async throws {
    let folder = try PhoneTempFolder().make()
    try folder.records.save([FixtureHost.record, FixtureToolComparison.record])
    let metrics = FixtureMachineLoad(factsEnabled: true)
    let home = FixtureWorld(machineLoad: metrics)
    let work = FixtureWorld(machineLoad: metrics)
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: try FixtureHost.keys(), life: FakeLife(), names: FakeName(),
        colorFor: { _ in "#4ade80" }, build: "test", makeDialer: { url in
            url == FixtureHost.awayEndpoint ? FixtureDialer(world: work, comparison: .work) :
                FixtureDialer(world: home, comparison: .home)
        }, hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    defer { Task { await model.stop(); folder.remove() } }
    await phoneEventually("Both paired") {
        model.hosts.count == 2 && model.hosts.allSatisfy { $0.state == .ready && !$0.catchingUp }
    }
    let controls = PhoneAgentControls(model)
    let store = PhoneMachineHealth.live(model)
    let rows = PhoneRoot.workspacesValues(hosts: model.hosts, facts: [:], notificationsOff: false, now: Date()).machines
    var targets = [PhoneAgentDetails.Target]()
    for row in rows {
        let selection = try #require(PhoneMachineDetails.Selection(row, store: store))
        let details = try #require(PhoneMachineDetails(row, selection: selection, store: store, controls: controls))
        let target = try #require(details.activity.first(where: { $0.id == "tab-rule" })?.target)
        let current = controls.details(in: details.home)
        #expect(target.id.recordID == row.id && target.pairing == selection.link.source.hostID)
        #expect(current.current(target)?.machine == row.machine.name)
        for previous in targets { #expect(current.current(previous) == nil) }
        targets.append(target)
    }
    #expect(targets.count == 2 && Set(targets.map(\.pairing)).count == 2)
    #expect(await metrics.reads == 0)
    #expect(await metrics.factReads == 0)
    #expect(model.chat == nil && model.terminal == nil)
}
#endif
