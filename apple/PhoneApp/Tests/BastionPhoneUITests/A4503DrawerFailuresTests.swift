import Foundation
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a4503_countsVerifiedChatsOnlyAndNeverOpensOrRetriesOne() async throws {
    var snapshot = phoneSnapshot(workspace: BastionID.make(), chat: BastionID.make(), lastSeq: 2)
    snapshot.projects[0].kind = .git
    snapshot.projects[0].createdMs = 1
    snapshot.workspaces[0].createdMs = 2
    snapshot.agents = AgentSamples.agents.filter { $0.agentID == "claude" }
    var failed = snapshot.chats[0]
    failed.agent = "claude"
    failed.createdMs = 3
    failed.activeMs = 200
    failed.lastTurn = .with {
        $0.seq = 2
        $0.completedMs = 200
        $0.status = .failed
    }
    failed.failureSetAside = false
    var queued = failed
    queued.chatID = BastionID.make()
    queued.state = .exited
    queued.queued = 1
    snapshot.chats = [failed, queued]
    var reset = phoneSession(chat: queued.chatID, seq: queued.lastSeq)
    reset.chat = queued
    reset.queue = [.with { $0.promptID = "queued" }]
    let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
    defer { Task { await setup.end() } }
    await setup.host.set(snapshot: snapshot)
    await setup.host.set(session: reset, for: queued.chatID)
    let model = setup.model
    model.start()
    model.setActive(true, chatID: nil)
    setup.notifier.sceneChanged(active: true)
    await phoneEventually("current paired Mac") { model.agentSource(on: setup.record.id) != nil }
    let controls = PhoneAgentControls(model)
    let needs = NeedsYouValues.of(hosts: model.hosts, facts: model.chatFacts, answers: NeedsYouAnswers().state, now: .now)
    let rows = PhoneRoot.drawerRows(hosts: model.hosts, facts: model.chatFacts, now: .now)
    let home = PhoneHomeValues.of(rows: rows, needsYou: needs, machines: [], hosts: model.hosts)
    func count(_ scope: PhoneHomeValues) -> Int {
        NeedsYouFailedTurns.drawerCount(in: scope, controls: controls, hosts: model.hosts)
    }
    // A queued prompt supersedes that chat's recorded failure. No session is opened to investigate it.
    #expect(count(home) == 1)
    #expect(await setup.host.subscribes.filter { $0.hasPrefix("session:") }.isEmpty)
    model.watchChat(queued.chatID, on: setup.record.id)
    await phoneEventually("current queue") { !model.chatCatchingUp && model.chat?.state.lastSeq == 2 }
    var event = BNAgentEvent()
    event.seq = 3
    event.notice.level = .error
    event.notice.action = "retry"
    event.notice.text = "Start failed"
    try await setup.host.pushSessionEvent(event, chat: queued.chatID)
    await phoneEventually("verified failed start") { model.watchedRetry() != nil }
    #expect(count(home) == 2)
    model.unwatchChat()
    #expect(count(home) == 2)
    #expect(home.needsYou == 0 && needs.shippingNote == nil)
    let row = try #require(rows.first)
    var scoped = home
    scoped.rows[0].chats.removeAll { $0.id == queued.chatID }
    #expect(count(scoped) == 1)
    scoped.rows[0].chats.append(try #require(row.chats.first { $0.id == failed.chatID }))
    #expect(count(scoped) == 0)
    scoped.rows = [row, row]
    #expect(count(scoped) == 0)
    #expect(NeedsYouFailedTurns.drawerCount(in: home, controls: controls, hosts: []) == 0)
    #expect(NeedsYouFailedTurns.drawerCount(in: home, controls: controls, hosts: model.hosts + model.hosts) == 0)
    var stale = needs
    stale.stale = true
    #expect(count(.of(rows: rows, needsYou: stale, machines: [], hosts: model.hosts)) == 0)
    failed.failureSetAside = true
    try await setup.host.pushHostEvent(.with { $0.chatUpserted = failed })
    await phoneEventually("failure set aside") { model.hosts.first?.work.chats.contains(failed) == true }
    #expect(count(home) == 1)
    let sends = await setup.host.commands.filter {
        switch $0 {
        case .checkedChatAction, .retryChat, .interruptChat, .sendPrompt, .readEvents, .answerApproval: true
        default: false
        }
    }
    #expect(sends.isEmpty)
    #expect(await setup.host.subscribes.filter { $0.hasPrefix("session:") } == ["session:\(queued.chatID)"])
    await model.stop()
    #expect(count(home) == 0)
}

@MainActor @Test func a4503_failureNoteLeavesWaitingShippingAndSearchAlone() {
    var drawer = PhoneDrawerValues(needsYou: 2, needsDetail: "2 waiting", shippingNote: "1 ready to ship")
    func label() -> String {
        PhoneDrawer.placeLabel("Needs you", badge: drawer.needsYou, note: drawer.shippingNote, failureNote: drawer.failureNote)
    }
    #expect(drawer.failureNote == nil && label() == "Needs you, 2 to answer, 1 ready to ship")
    drawer.failedChats = 3
    #expect(label() == "Needs you, 2 to answer, 1 ready to ship, 3 failed")
    for grouping in [PhoneDrawerGrouping.status, .stages, .groups] {
        let results = PhoneDrawerSearchResults(query: "Needs you", values: drawer, actions: PhoneDrawerActions(), grouping: grouping)
        #expect(results.places.map(\.id) == [.needsYou])
        #expect(results.places.first?.detail == "2 waiting")
        #expect(results.commands.isEmpty)
    }
    drawer.shippingNote = nil
    #expect(label() == "Needs you, 2 to answer, 3 failed")
    drawer.needsYou = 0
    #expect(label() == "Needs you, 3 failed")
    drawer.failedChats = 0
    #expect(label() == "Needs you")
}
