import Foundation
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@MainActor private final class A3849Visit {
    var visible = true
    var replies = 0

    func closeDuringRead(_ chat: BNChat) throws -> RecentToolHistory {
        visible = false
        replies += 1
        let request = try #require(RecentToolHistory.target(chat))
        return try #require(RecentToolHistory(.with { $0.target = request; $0.firstSeq = 2 }, target: request))
    }
}

@MainActor @Test func a3849_onlyAnExplicitVisibleRequestWithAnExactCursorMayReadWithoutWatching() async throws {
    var snapshot = phoneSnapshot(workspace: BastionID.make(), chat: BastionID.make())
    snapshot.projects[0].kind = .git
    snapshot.projects[0].organizationID = BastionID.make()
    snapshot.projects[0].createdMs = 1
    snapshot.workspaces[0].createdMs = 2
    snapshot.agents = AgentSamples.agents.filter { $0.agentID == "claude" }
    snapshot.chats[0].agent = "claude"
    snapshot.chats[0].createdMs = 3
    snapshot.chats[0].lastSeq = 5
    snapshot.chats[0].pendingApprovals = 1
    snapshot.chats[0].state = .requiresAction
    let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
    defer { Task { await setup.end() } }
    await setup.host.set(snapshot: snapshot)
    setup.model.start()
    setup.model.setActive(true, chatID: nil)
    setup.notifier.sceneChanged(active: true)
    await phoneEventually("agent with a pending approval") {
        guard let host = setup.model.hosts.first else { return false }
        return host.state == .ready && !host.catchingUp && host.work.chats.first?.pendingApprovals == 1
    }
    let subscriptions = await setup.host.subscribes
    let visit = A3849Visit()
    let controls = PhoneAgentControls(setup.model)
    let rows = PhoneRoot.drawerRows(hosts: setup.model.hosts, facts: [:], now: Date())
    let home = PhoneHomeValues.of(rows: rows, needsYou: 1, machines: [])
    let details = controls.details(in: home)
    let row = try #require(rows.first)
    let agent = try #require(details.agents(row).first)
    let family = try #require(PhoneAgentFamily(agent.target, in: details))
    let access = try #require(controls.toolAccess(family.id, in: home) { visit.visible })
    let source = try #require(controls.recordedTurns(access))
    let target = try #require(source.recentTarget())
    func requests() async -> [BNReadRecentTools] {
        await setup.host.commands.compactMap { command in
            if case .readRecentTools(let request) = command { return request }
            return nil
        }
    }

    var changed = target.chat
    changed.lastSeq += 1
    let stale = PhoneAgentTurnsSource.RecentTarget(agent: target.agent, machine: target.machine, chat: changed)
    #expect(await source.recentCalls(stale) { true } == nil)
    #expect(await source.recentCalls(target) { false } == nil)
    var held = source
    held.historyHeld = { true }
    #expect(held.recentTarget() == nil)
    #expect(await held.recentCalls(target) { true } == nil)
    #expect(await requests().isEmpty)
    let answer = await source.recentCalls(target) { true }
    guard case .failure(let issue) = answer else { Issue.record("Expected an unavailable command"); return }
    #expect(!issue.message.isEmpty)
    let expected = try #require(RecentToolHistory.target(target.chat))
    #expect(await requests() == [expected])
    #expect(expected.chatID == target.agent.target.id.chatID && expected.workspaceID == target.agent.target.id.workspaceID)
    #expect(expected.throughSeq == 5 && expected.chatCreatedMs == 3)

    var delayed = source
    delayed.recentQuery = { try await visit.closeDuringRead($0) }
    #expect(await delayed.recentCalls(target) { true } == nil)
    #expect(visit.replies == 1 && source.recentTarget() == nil)
    visit.visible = true
    setup.model.modelListsConnection[setup.record.id, default: 0] += 1
    #expect(source.recentTarget() == nil)
    #expect(await source.recentCalls(target) { true } == nil)
    #expect(await requests() == [expected])
    #expect(await setup.host.subscribes == subscriptions)
    #expect(await setup.answers().isEmpty)
    #expect(setup.model.chat == nil && setup.model.hosts.first?.work.chats.first?.pendingApprovals == 1)
}
