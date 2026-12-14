import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI
#if os(macOS)
import AppKit
#endif

@MainActor @Test func a3906_activityFollowsTheLiveMacAndMakesNoNewRequests() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
    defer { Task { await setup.end() } }
    var snapshot = phoneSnapshot(chatState: .running)
    snapshot.projects[0].kind = .git
    snapshot.chats[0].agent = "claude"
    var waiting = snapshot.chats[0]
    waiting.chatID = "approval"
    waiting.title = "Branch check"
    waiting.agent = "codex"
    waiting.state = .requiresAction
    snapshot.chats.append(waiting)
    await setup.host.set(snapshot: snapshot)
    let model = setup.model
    let store = PhoneMachineHealth.live(model)
    model.start()
    model.setActive(true, chatID: nil)
    await phoneEventually("Current Mac") { model.hosts.first?.work.chats.count == 2 && model.hosts.first?.catchingUp == false }
    let machines = PhoneRoot.workspacesValues(hosts: model.hosts, facts: [:], notificationsOff: false, now: Date()).machines
    let mac = try #require(machines.first)
    let selection = try #require(PhoneMachineDetails.Selection(mac, store: store))
    func current() -> PhoneMachineDetails? { PhoneMachineDetails(mac, selection: selection, store: store) }
    let initial = try #require(current())
    #expect(initial.activity.count == 2 && initial.storage == nil)
    #expect(initial.activity.contains { $0.id == "approval" && $0.line.contains("Codex") && $0.state == .needsYou })
    #expect(initial.activity.contains { $0.id == "chat-1" && $0.line.contains("Claude") && $0.state == .working })
    #if os(macOS)
    var actions = WorkspacesActions.none
    actions.machineHealth = store
    let list = MachinesSheetList(machines: machines, actions: actions)
        .environment(\.scenePhase, .active).frame(width: 320)
    let (window, root) = PhoneSnapshot.laidOutView(of: list, dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    func node(_ id: String) -> A3012Node? {
        root.layoutSubtreeIfNeeded()
        return a3012Nodes(root).first { $0.id == id }
    }
    let detail = "machines.details.\(mac.id).chat.approval"
    let title = "machines.details.\(mac.id).title"
    let row = try #require(node("machines.row." + mac.id))
    #expect(node(detail) == nil)
    #expect(row.press())
    await phoneEventually("Expanded Mac") { node(detail) != nil }
    #expect(node(detail)?.object.accessibilityLabel?()?.contains("Branch check") == true)
    #expect(node("machines.thisPhone") != nil)
    #endif

    waiting.state = .idle
    try await setup.host.pushHostEvent(.with { $0.chatUpserted = waiting })
    await phoneEventually("Only the other chat remains active") { current()?.activity.map(\.id) == ["chat-1"] }
    #if os(macOS)
    await phoneEventually("Activity updated in place") { node(detail) == nil && node(title) != nil }
    #endif
    var stale = mac
    stale.link = .problem(.unreachable)
    #expect(PhoneMachineDetails.Selection(stale, store: store) == nil)
    stale = mac
    stale.address = "changed"
    #expect(PhoneMachineDetails(stale, selection: selection, store: store) == nil)
    let before = try #require(model.hosts.first?.commandGeneration)
    await setup.host.dropAll()
    await phoneEventually("Mac reconnected with a different command generation") {
        model.hosts.first?.commandGeneration != before && model.hosts.first?.catchingUp == false
    }
    #expect(current() == nil)
    #if os(macOS)
    await phoneEventually("A different command connection clears the selection") { node(title) == nil }
    #endif
    let reads = await setup.host.commands.filter {
        switch $0 {
        case .readMachineHealth, .readMachineLoad, .readMachineFacts, .restartMachine, .setKeepAwake: true
        default: false
        }
    }
    #expect(reads.isEmpty && model.chat == nil && model.terminal == nil)
}

#if DEBUG || targetEnvironment(simulator)
@MainActor @Test func a3906_matchingWorkspaceIDsOnTwoMacsNeverShareHealthOrSelection() async throws {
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
    await phoneEventually("Two live Macs") {
        model.hosts.count == 2 && model.hosts.allSatisfy { $0.state == .ready && !$0.catchingUp }
    }
    let rows = PhoneRoot.workspacesValues(hosts: model.hosts, facts: [:], notificationsOff: false, now: Date()).machines
    let first = try #require(rows.first { $0.id == FixtureHost.record.id })
    let second = try #require(rows.first { $0.id == FixtureToolComparison.record.id })
    let store = PhoneMachineHealth.live(model)
    store.follow(rows)
    store.read(first.id)
    await phoneEventually("One verified report") { store.loadTarget(first) != nil }
    let choice = try #require(PhoneMachineDetails.Selection(first, store: store))
    let other = try #require(PhoneMachineDetails.Selection(second, store: store))
    let details = try #require(PhoneMachineDetails(first, selection: choice, store: store))
    #expect(store.showsHealth(first))
    #expect(details.storage?.contains("782 GB of 994 GB used") == true && details.storage?.contains("Measured") == true)
    #expect(PhoneMachineDetails(second, selection: choice, store: store) == nil)
    let remote = try #require(PhoneMachineDetails(second, selection: other, store: store))
    #expect(remote.storage == nil && remote.recordID == second.id)
    #expect(remote.activity.contains { $0.id == "tab-rule" })
    var report = try #require(store.entry(first.id).health)
    report.diskFreeBytes = report.diskTotalBytes + 1
    #expect(PhoneMachineDetails.storage(report) == nil)
    report.diskFreeBytes = 0
    report.nowMs = 0
    #expect(PhoneMachineDetails.storage(report) == nil)

    model.add(FixtureHost.record)
    await phoneEventually("New pairing connection") {
        guard let next = PhoneMachineDetails.Selection(first, store: store) else { return false }
        return next != choice
    }
    #expect(PhoneMachineDetails(first, selection: choice, store: store) == nil)
    let replaced = try #require(PhoneMachineDetails.Selection(first, store: store))
    #expect(!store.showsHealth(first))
    #expect(PhoneMachineDetails(first, selection: replaced, store: store)?.storage == nil)
    #expect(PhoneMachineDetails(second, selection: other, store: store) != nil)
    #expect(await metrics.reads == 0)
    #expect(await metrics.factReads == 0)
}
#endif
