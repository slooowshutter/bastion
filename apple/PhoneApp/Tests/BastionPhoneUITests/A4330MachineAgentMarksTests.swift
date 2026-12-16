import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI
#if os(macOS)
import AppKit
#endif

@MainActor @Test func a4330_multipleTurnsAndAnApprovalShareOneWorkspace() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
    defer { Task { await setup.end() } }
    var snapshot = phoneSnapshot(chatState: .running)
    snapshot.projects[0].kind = .git
    var child = snapshot.chats[0]
    child.parentChatID = child.chatID
    child.chatID = "child"
    child.state = .compacting
    var waiting = child
    waiting.chatID = "waiting"
    waiting.pendingApprovals = 1
    snapshot.chats += [child, waiting]
    await setup.host.set(snapshot: snapshot)
    let model = setup.model
    let store = PhoneMachineHealth.live(model)
    model.start()
    model.setActive(true, chatID: nil)
    await phoneEventually("Current machine") {
        model.hosts.first?.catchingUp == false && model.hosts.first?.work.chats.count == 3
    }
    let watches = await setup.host.subscribes
    let machines = PhoneRoot.workspacesValues(hosts: model.hosts, facts: [:], notificationsOff: false, now: Date()).machines
    let mac = try #require(machines.first)
    #expect(mac.workLine == "1 workspace · 1 needs you")
    let live = try #require(store.detailsLink(mac))
    let agents = try #require(live.cardAgents)
    #expect(live.running == 2 && agents.line == "2 agents at work · 1 waiting")
    #expect(agents.overflow == 0)
    let choice = try #require(PhoneMachineDetails.Selection(mac, store: store))
    let details = try #require(PhoneMachineDetails(mac, selection: choice, store: store))
    #expect(Set(agents.marks) == Set(details.activity.map(\.id)))
    #expect(agents.marks.contains(waiting.chatID))
    #if os(macOS)
    var actions = WorkspacesActions.none
    actions.machineHealth = store
    let list = MachinesSheetList(machines: machines, actions: actions)
        .environment(\.scenePhase, .active).frame(width: 320)
    let (window, root) = PhoneSnapshot.laidOutView(of: list, dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    func label() -> String? {
        root.layoutSubtreeIfNeeded()
        return a3012Nodes(root).first { $0.id == "machines.row." + mac.id }?.object.accessibilityLabel?()
    }
    #expect(label()?.contains(agents.line) == true)
    #endif

    child.state = .idle
    try await setup.host.pushHostEvent(.with { $0.chatUpserted = child })
    await phoneEventually("The live mark disappears") {
        store.detailsLink(mac)?.cardAgents?.line == "1 agent at work · 1 waiting"
    }
    #if os(macOS)
    await phoneEventually("VoiceOver follows the host") { label()?.contains("1 agent at work · 1 waiting") == true }
    #endif
    var stale = mac
    stale.address = "different"
    #expect(store.detailsLink(stale)?.cardAgents == nil)
    #expect(await setup.host.subscribes == watches)
    #expect(model.chat == nil && model.terminal == nil)
}

@MainActor @Test func a4330_onlyVerifiedActiveChatsHaveMarksAndSleepKeepsItsOwnScope() throws {
    let sample = phoneSnapshot(chatState: .running)
    var host = NeedsYouChiefSample.host
    host.record.firstHostID = "paired"
    host.host.epoch = 1
    host.commandGeneration = 1
    host.work = WorkState()
    host.work.workspaces = sample.workspaces
    host.work.projects = sample.projects
    host.work.projects[0].kind = .git
    let connection = Connection(dialer: FixtureDialer(), credentials: Credentials(deviceID: BastionID.make(), token: "", build: "test"))
    func live(_ mac: PhoneHost) -> PhoneMachineLink? {
        PhoneMachineLink(mac.id, hosts: [mac], connection: connection, generation: 1)
    }
    let quiet = try #require(live(host)?.cardAgents)
    #expect(quiet.line == "No agent at work" && quiet.marks.isEmpty && quiet.overflow == 0)
    host.work.chats = (0..<(AgentMark.machineLimit + 2)).map { index in
        var chat = sample.chats[0]
        chat.chatID = "turn-\(index)"
        if index == 0 { chat.state = .requiresAction }
        return chat
    }
    let active = try #require(live(host)?.cardAgents)
    #expect(active.running == AgentMark.machineLimit + 1 && active.waiting == 1)
    #expect(active.marks == host.work.chats.prefix(AgentMark.machineLimit).map(\.chatID))
    #expect(active.overflow == 2)
    #expect(AgentMark.pattern("5") == [true, false, true, true, false, true, true, true, true])

    let checks: [(inout PhoneHost) -> Void] = [
        { $0.catchingUp = true }, { $0.row = .unreachable }, { $0.host.epoch = nil },
        { $0.work.chats[0].chatID = "" }, { $0.work.chats.append($0.work.chats[0]) },
        { $0.work.workspaces += $0.work.workspaces }, { $0.work.projects += $0.work.projects },
        { $0.work.workspaces[0].moveID = "moving" }, { $0.work.chats[0].state = .UNRECOGNIZED(99) }
    ]
    for edit in checks {
        var changed = host
        edit(&changed)
        #expect(live(changed)?.cardAgents == nil)
    }
    host.work.projects[0].chief = true
    #expect(live(host)?.cardAgents?.marks.isEmpty == true)
    #expect(live(host)?.running == active.running)
    host.work.chats[0].chatID = ""
    #expect(live(host)?.running == active.running)
}
