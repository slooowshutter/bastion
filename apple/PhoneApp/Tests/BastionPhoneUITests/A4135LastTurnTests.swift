import Foundation
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor private func a4135Setup() async throws -> A710Setup {
    var snapshot = phoneSnapshot(lastSeq: 2)
    snapshot.projects[0].kind = .git
    snapshot.projects[0].organizationID = "studio"
    snapshot.workspaces[0].createdMs = 1
    snapshot.agents = AgentSamples.agents.filter { $0.agentID == "claude" }
    snapshot.chats[0].agent = "claude"
    snapshot.chats[0].createdMs = 2
    snapshot.chats[0].activeMs = 200
    snapshot.chats[0].lastTurn = .with {
        $0.status = .failed
        $0.seq = 2
        $0.completedMs = 200
        $0.durationMs = 0
    }
    var reset = phoneSession(seq: 2)
    reset.chat = snapshot.chats[0]
    let setup = try await A710Setup.make(session: reset, bundle: nil, inFront: true, start: false)
    await setup.host.set(snapshot: snapshot)
    setup.model.start()
    setup.model.setActive(true, chatID: nil)
    setup.notifier.sceneChanged(active: true)
    await phoneEventually("ready host") {
        setup.model.hosts.first?.state == .ready && setup.model.hosts.first?.catchingUp == false
    }
    return setup
}

@MainActor @Test func a4135_unopenedFailureAppearsWithoutSendingOrWatchingAndExitClosesInspection() async throws {
    let setup = try await a4135Setup()
    defer { Task { await setup.end() } }
    let model = setup.model
    let controls = PhoneAgentControls(model)
    let rows = PhoneRoot.drawerRows(hosts: model.hosts, facts: model.chatFacts, now: Date())
    let row = try #require(rows.first)
    let list = PhoneRoot.workspacesValues(hosts: model.hosts, facts: model.chatFacts, notificationsOff: false, now: Date())
    #expect(list.workspaces.first?.state == .failed)
    #expect(row.displayWorkspace.detail == "Failed · 0s")
    #expect(row.chats.first?.displayState == .failed)
    #expect(row.chats.first?.unread != nil)
    let groups = PhoneAgentsFilter(state: .failed).groups(rows: rows, projects: [], page: .agents)
    #expect(groups.first?.agentCount == 1)
    let home = PhoneHomeValues.of(rows: rows, needsYou: 0, machines: [])
    let agent = try #require(controls.details(in: home).agents(row).first)
    #expect(agent.lastTurn?.outcomeLine == "Failed · 0s")
    #expect(controls.action(agent) == nil)
    let card = try #require(PhoneHomeNeedsChat.live(rows, model: model).first)
    #expect(card.status == .failed && card.current(model))
    #expect(NeedsYouValues.of(hosts: model.hosts, facts: [:], answers: .init(), now: Date()).count == 0)

    var chat = try #require(model.hosts.first?.work.chats.first)
    chat.state = .exited
    chat.lastSeq += 1
    try await setup.host.pushHostEvent(.with { $0.chatUpserted = chat })
    await phoneEventually("session exited") { model.hosts.first?.work.chats.first == chat }
    #expect(controls.details(in: home).current(agent.target) == nil)
    #expect(!card.current(model))
    let exited = PhoneRoot.drawerRows(hosts: model.hosts, facts: [:], now: Date())
    #expect(exited.first?.displayWorkspace.state == .failed)
    #expect(model.chat == nil && model.chatFacts.isEmpty)
    #expect(await setup.host.subscribes.allSatisfy { !$0.hasPrefix("session:") })
    #expect(setup.center.posted.isEmpty)
    #expect(await setup.host.commands.allSatisfy { command in
        switch command {
        case .answerApproval, .retryChat, .sendPrompt, .checkedChatAction, .readEvents: false
        default: true
        }
    })
}

@MainActor @Test func a4135_onlyNewerSessionBoundariesSupersedeTheRecordedOutcome() async throws {
    let setup = try await a4135Setup()
    defer { Task { await setup.end() } }
    let model = setup.model
    model.watchChat("chat-1", on: setup.record.id)
    await phoneEventually("current session") { model.chat?.state.lastSeq == 2 && !model.chatCatchingUp }
    func outcome() -> String? { model.hosts.first?.displayTurns()["chat-1"]?.outcomeLine }
    try await setup.host.pushSessionEvent(.with {
        $0.seq = 3
        $0.notice.level = .info
    }, chat: "chat-1")
    await phoneEventually("later read receipt") { model.chatFacts["chat-1"]?.seenSeq == 3 }
    #expect(outcome() == "Failed · 0s")
    var events = phoneTurn("new", from: 4, status: .completed)
    events[0].tsMs = 300
    events[1].tsMs = 400
    events[1].turnCompleted.durationMs = 100
    try await setup.host.pushSessionEvent(events[0], chat: "chat-1")
    await phoneEventually("new start") { model.chat?.state.lastSeq == 4 }
    #expect(outcome() == nil)
    try await setup.host.pushSessionEvent(events[1], chat: "chat-1")
    await phoneEventually("new completion") { model.chat?.state.lastSeq == 5 }
    #expect(outcome()?.hasPrefix("Finished in ") == true)
    let rows = PhoneRoot.drawerRows(hosts: model.hosts, facts: model.chatFacts, now: Date())
    #expect(PhoneHomeNeedsChat.live(rows, model: model).isEmpty)
    let original = try #require(model.hosts.first)
    let replacements: [(inout PhoneHost) -> Void] = [
        { $0.record.id += "-other" }, { $0.record.firstHostID = "another" },
        { $0.work.chats[0].createdMs += 1 }, { $0.work.workspaces[0].createdMs += 1 },
        { $0.host.epoch = ($0.host.epoch ?? 0) &+ 1 },
    ]
    for replace in replacements {
        var changed = original
        replace(&changed)
        #expect(changed.displayTurns()["chat-1"]?.status == .failed)
    }
    var conflict = original
    conflict.work.chats[0].lastTurn.seq = 5
    conflict.work.chats[0].lastSeq = 5
    #expect(conflict.displayTurns().isEmpty)
    try await setup.host.pushHostEvent(.with { $0.chatRemoved.id = "chat-1" })
    await phoneEventually("removed session evidence") { model.hosts.first?.sessionTurns.isEmpty == true }
}

@MainActor @Test func a4135_waitsAndWorkingTakePrecedenceAndInterruptionIsNotFailure() async throws {
    let setup = try await a4135Setup()
    defer { Task { await setup.end() } }
    let original = try #require(setup.model.hosts.first)
    func row(_ host: PhoneHost) throws -> PhoneDrawerRow {
        try #require(PhoneRoot.drawerRows(hosts: [host], facts: [:], now: Date()).first)
    }
    var host = original
    host.work.chats[0].lastTurn.status = .interrupted
    host.work.chats[0].lastTurn.clearDurationMs()
    let stopped = try row(host)
    #expect(stopped.displayWorkspace.detail == "Stopped" && stopped.displayWorkspace.state == .unread)
    #expect(PhoneAgentsFilter(state: .failed).groups(rows: [stopped], projects: [], page: .agents).isEmpty)
    host = original
    host.work.chats[0].state = .running
    #expect(try row(host).displayWorkspace.state == .working)
    host.work.chats[0].pendingApprovals = 1
    #expect(try row(host).displayWorkspace.state == .needsYou)
    let invalid: [(inout PhoneHost) -> Void] = [
        { $0.catchingUp = true }, { $0.state = .disconnected }, { $0.work.chats[0].queued = 1 },
        { $0.work.chats[0].lastTurn.seq += 1 }, { $0.work.chats[0].state = .limitWait },
        { $0.work.chats += $0.work.chats }, { $0.work.workspaces += $0.work.workspaces },
    ]
    for change in invalid {
        var changed = original
        change(&changed)
        #expect(changed.displayTurns().isEmpty)
    }
    host = original
    host.work.chats[0].clearLastTurn()
    #expect(try row(host).displayWorkspace.state == .unread)
    let watched = ["chat-1": PhoneChatFacts(seenSeq: 2, lastTurnFailed: true, approvalTool: "")]
    #expect(PhoneRoot.drawerRows(hosts: [host], facts: watched, now: Date()).first?.displayWorkspace.state == .failed)
}
