import Testing
import Foundation

@testable import BastionKit
@testable import BastionPhoneUI

@MainActor private final class A3831Selection {
    var selected = true
    var replies = 0

    func closeReturning(_ item: AgentTurnCalls.Request) throws -> AgentTurnPreview {
        replies += 1
        selected = false
        let target = try #require(AgentTurnPreview.target(item))
        let reply = BNTurnPreview.with {
            $0.target = target
            $0.prompt = "Check the labels."
            $0.response = "The labels match."
        }
        return try #require(AgentTurnPreview(reply, request: item))
    }
}

@MainActor @Test func a3831_onlyTheSelectedTurnCanReadAndAChangedAgentDropsTheResponse() async throws {
    var snapshot = phoneSnapshot(workspace: BastionID.make(), chat: BastionID.make())
    snapshot.projects[0].kind = .git
    snapshot.projects[0].organizationID = BastionID.make()
    snapshot.projects[0].createdMs = 1
    snapshot.workspaces[0].createdMs = 2
    snapshot.chats[0].createdMs = 3
    snapshot.chats[0].agent = "claude"
    snapshot.agents = AgentSamples.agents.filter { $0.agentID == "claude" }
    let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
    defer { Task { await setup.end() } }
    await setup.host.set(snapshot: snapshot)
    setup.model.start()
    setup.model.setActive(true, chatID: nil)
    setup.notifier.sceneChanged(active: true)
    await phoneEventually("Agent on the current Mac") {
        guard let host = setup.model.hosts.first else { return false }
        return host.state == .ready && !host.catchingUp && host.work.chats.count == 1
    }
    let selection = A3831Selection()
    let controls = PhoneAgentControls(setup.model)
    let rows = PhoneRoot.drawerRows(hosts: setup.model.hosts, facts: [:], now: Date())
    let home = PhoneHomeValues.of(rows: rows, needsYou: 0, machines: [])
    let row = try #require(rows.first)
    let details = controls.details(in: home)
    let agent = try #require(details.agents(row).first)
    let family = try #require(PhoneAgentFamily(agent.target, in: details))
    let access = try #require(controls.toolAccess(family.id, in: home) { selection.selected })
    let live = try #require(controls.recordedTurns(access))
    let visit = try #require(live.request(in: .gmt))
    var usage = BNUsageReport()
    usage.rows = [.with {
        $0.chatID = visit.query.chatID
        $0.turnID = "measured"
        $0.tsMs = visit.query.toMs - 1
        $0.turns = 1
        $0.keys = [visit.query.workspaceID, visit.query.chatID + "/measured", "completed", "missing", "reported"]
    }]
    let report = try #require(AgentTurnReport(usage, request: visit.query, hostID: live.machine.source.hostID))
    let turn = try #require(report.turns.first)
    let item = try #require(AgentTurnCalls.Request(turn: turn, in: report))
    let foreign = try #require(AgentTurnReport(usage, request: visit.query, hostID: BastionID.make()))
    let other = try #require(AgentTurnCalls.Request(turn: turn, in: foreign))
    let watches = await setup.host.subscribes
    func requests() async -> [BNReadTurnPreview] {
        await setup.host.commands.compactMap { command in
            if case .readTurnPreview(let target) = command { return target }
            return nil
        }
    }
    for (candidate, open) in [(other, true), (item, false)] {
        do {
            _ = try await live.readPreview(candidate, in: report, visit: visit) { open }
            Issue.record("Accepted a hidden or unrelated turn")
        } catch is CancellationError {}
    }
    #expect(await requests().isEmpty)
    do {
        _ = try await live.readPreview(item, in: report, visit: visit) { true }
        Issue.record("This test host has no preview")
    } catch {
        #expect(!(error is CancellationError))
    }
    let expected = try #require(AgentTurnPreview.target(item))
    #expect(await requests() == [expected])
    #expect(expected.workspaceID == visit.query.workspaceID && expected.chatID == visit.query.chatID)
    #expect(expected.chatCreatedMs == 3 && expected.outcome == .completed)
    #expect(expected.turnID == "measured" && expected.usageMs == visit.query.toMs - 1)

    var delayed = live
    delayed.previewQuery = { request in try await selection.closeReturning(request) }
    for _ in 0..<2 {
        do {
            _ = try await delayed.readPreview(item, in: report, visit: visit) { true }
            Issue.record("Presented a preview after the agent changed")
        } catch is CancellationError {}
    }
    #expect(selection.replies == 1)
    #expect(await requests() == [expected])
    #expect(await setup.host.subscribes == watches)
    #expect(setup.model.chat == nil)
}
