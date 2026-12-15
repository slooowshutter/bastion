import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a4222_railProgressFollowsOnlyTheVerifiedVisibleTurnWithoutWatchingIt() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
    defer { Task { await setup.end() } }
    let model = setup.model
    // LocalNotifier independently subscribes when an approval arrives.
    // Isolate subscriptions made by this panel.
    model.notifyChanged = nil
    let record = setup.record.id
    let controls = PhoneAgentControls(model)
    var snapshot = phoneSnapshot(chatState: .running, lastSeq: 1)
    snapshot.projects[0].kind = .git
    snapshot.projects[0].createdMs = 1000
    snapshot.workspaces[0].createdMs = 2000
    snapshot.agents = AgentSamples.agents
    snapshot.chats[0].createdMs = 3000
    snapshot.chats[0].agent = "claude"
    snapshot.chats[0].activeMs = 6000
    snapshot.chats[0].turnStartedMs = 4000
    await setup.host.set(snapshot: snapshot)
    model.start()
    model.setActive(true, chatID: nil)
    await phoneEventually("Current agent") { model.agentSource(on: record) != nil }
    let watches = await setup.host.subscribes
    func requests() async -> Int {
        await setup.host.commands.count { if case .setPresence = $0 { return false }; return true }
    }
    let before = await requests()
    func panel() -> PhoneRailHome {
        let rows = PhoneRoot.drawerRows(hosts: model.hosts, facts: [:], now: Date())
        let mac = PhoneMachineRow(recordID: record, machine: .home, address: "", link: .connected)
        var home = PhoneHomeValues.of(rows: rows, needsYou: 0, machines: [mac])
        home.syncedRecordIDs = [record]
        return PhoneRailHome(values: home, details: controls.details(in: home), pick: { _ in Issue.record("Unexpected route") })
    }
    let original = panel()
    let agent = try #require(original.working.first)
    let offset = model.hostClock(of: record).offset
    #expect(agent.turnStarted == Date(timeIntervalSince1970: 4 - offset))
    #expect(agent.state == "Running")
    let noClock = PhoneAgentDetails(home: original.values, hosts: model.hosts, sources: PhoneDrawerGroups.live(model),
                                    generations: model.modelListsConnection)
    let unknown = PhoneRailHome(values: original.values, details: noClock, pick: { _ in })
    #expect(unknown.working.count == 1 && unknown.working.first?.turnStarted == nil)
    for edit: (inout PhoneHomeValues) -> Void in [
        { $0.machines[0].link = .connecting }, { $0.syncedRecordIDs = [] },
        { $0.machines += original.values.machines }, { $0.rows += original.values.rows },
        { $0.rows[0].chats[0].createdMs += 1 }
    ] {
        var changed = original.values
        edit(&changed)
        #expect(PhoneRailHome(values: changed, details: original.details, pick: { _ in }).working.isEmpty)
    }
    #if os(macOS)
    func label(_ panel: PhoneRailHome, visible: Bool = true, phase: ScenePhase = .active) throws -> String {
        let narrow = panel.environment(\.phoneDrawerVisible, visible).environment(\.scenePhase, phase)
            .frame(width: PhoneTheme.Drawer.width - PhoneTheme.Rail.width, height: 900)
        let (window, root) = PhoneSnapshot.laidOutView(of: narrow, dynamicTypeSize: PhoneTheme.largestTextSize)
        defer { window.orderOut(nil) }
        let item = try #require(a3012Nodes(root).first { $0.id == "rail.home.agent.\(record).\(agent.chat.id)" })
        let value: String? = item.object.accessibilityValue?() ?? nil
        return [item.object.accessibilityLabel?() ?? "", value ?? ""].joined(separator: " ")
    }
    let spoken = try label(original)
    #expect(spoken.contains(agent.chat.title) && spoken.contains(agent.machine) && spoken.contains(agent.state))
    #expect(spoken.contains("Current turn") && spoken.contains("Includes waits"))
    for fallback in try [label(original, visible: false), label(original, phase: .inactive), label(unknown)] {
        #expect(!fallback.contains("Current turn"))
    }
    #endif
    let generation = model.modelListsConnection[record]
    model.modelListsConnection[record, default: 0] += 1
    let replaced = panel()
    #expect(replaced.details.current(agent.target) == nil && replaced.working.first?.turnStarted == nil)
    model.modelListsConnection[record] = generation
    var chat = snapshot.chats[0]
    chat.turnStartedMs = 5000
    try await setup.host.pushHostEvent(.with { $0.chatUpserted = chat })
    await phoneEventually("New turn") { panel().working.first?.turnStarted == Date(timeIntervalSince1970: 5 - offset) }
    chat.clearTurnStartedMs()
    try await setup.host.pushHostEvent(.with { $0.chatUpserted = chat })
    await phoneEventually("No start from activity alone") {
        let current = panel().working
        return current.count == 1 && current.first?.turnStarted == nil
    }
    chat.pendingApprovals = 1
    try await setup.host.pushHostEvent(.with { $0.chatUpserted = chat })
    await phoneEventually("Waiting for approval") { panel().working.isEmpty }
    #expect(model.chat == nil)
    #expect(await setup.host.subscribes == watches)
    #expect(await requests() == before)
}
