import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI
#if os(macOS)
import AppKit
#endif

private func a3818Report(_ request: AgentTurnReport.Request, host: String) throws -> AgentTurnReport {
    var report = BNUsageReport()
    report.rows = [.with {
        $0.chatID = request.chatID
        $0.turnID = "measured"
        $0.tsMs = request.toMs - 1
        $0.turns = 1
        $0.keys = [request.workspaceID, request.chatID + "/measured", "completed", "missing", "reported"]
    }]
    return try #require(AgentTurnReport(report, request: request, hostID: host))
}

@MainActor private final class A3818Scene {
    let setup: A710Setup
    let controls: PhoneAgentControls
    var date = Date(timeIntervalSince1970: 1_800_000_000)
    var selected = true
    var visible = true
    var reads: [AgentTurnCalls.Request] = []

    init() async throws {
        var snapshot = phoneSnapshot(workspace: BastionID.make(), chat: BastionID.make())
        snapshot.projects[0].kind = .git
        snapshot.projects[0].organizationID = BastionID.make()
        snapshot.projects[0].createdMs = 1
        snapshot.workspaces[0].createdMs = 2
        snapshot.chats[0].createdMs = 3
        snapshot.chats[0].agent = "claude"
        snapshot.agents = AgentSamples.agents.filter { $0.agentID == "claude" }
        setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
        controls = PhoneAgentControls(setup.model)
        await setup.host.set(snapshot: snapshot)
        setup.model.start()
        setup.model.setActive(true, chatID: nil)
        setup.notifier.sceneChanged(active: true)
        await phoneEventually("recorded chat ready") { [model = setup.model] in
            model.hosts.first?.state == .ready && model.hosts.first?.work.chats.count == 1 && model.hosts.first?.catchingUp == false
        }
    }

    func source() throws -> PhoneAgentTurnsSource {
        let rows = PhoneRoot.drawerRows(hosts: setup.model.hosts, facts: [:], now: date)
        let home = PhoneHomeValues.of(rows: rows, needsYou: 0, machines: [])
        let row = try #require(rows.first)
        let details = controls.details(in: home)
        let item = try #require(details.agents(row).first)
        let family = try #require(PhoneAgentFamily(item.target, in: details))
        let access = try #require(controls.toolAccess(family.id, in: home) { self.selected })
        return try #require(controls.recordedTurns(access))
    }

    func sample(change: String = "") throws -> PhoneAgentTurnsSource {
        let live = try source()
        return .init(agent: live.agent, machine: live.machine, current: {
            guard let (chat, _) = live.current() else { return nil }
            return (chat, self.date)
        }, query: { [host = live.machine.source.hostID] request in
            try a3818Report(request, host: host)
        }, callQuery: { request in
            try await self.reply(request, change: change)
        })
    }

    private func reply(_ request: AgentTurnCalls.Request, change: String) throws -> AgentTurnCalls {
        reads.append(request)
        switch change {
        case "day": date.addTimeInterval(86_400)
        case "agent": selected = false
        case "visit": visible = false
        case "connection": setup.model.modelListsConnection[setup.record.id, default: 0] += 1
        default: break
        }
        return try #require(AgentTurnCalls(BNUsageReport(), request: request))
    }
}

@MainActor @Test func a3818_onlyTheOpenReportMayReadItsSelectedTurnOnTheSameConnection() async throws {
    let scene = try await A3818Scene()
    defer { Task { await scene.setup.end() } }
    let source = try scene.source()
    let visit = try #require(source.request(in: .gmt))
    let report = try a3818Report(visit.query, host: source.machine.source.hostID)
    let turn = try #require(report.turns.first)
    let item = try #require(AgentTurnCalls.Request(turn: turn, in: report))
    let other = try a3818Report(visit.query, host: "other")
    let wrong = try #require(AgentTurnCalls.Request(turn: turn, in: other))
    let watches = await scene.setup.host.subscribes
    func queries() async -> [BNUsageQuery] {
        await scene.setup.host.commands.compactMap { command in
            if case .usageQuery(let query) = command { return query }
            return nil
        }
    }
    for (request, shown) in [(wrong, true), (item, false)] {
        do {
            _ = try await source.readCalls(request, in: report, visit: visit) { shown }
            Issue.record("Accepted a hidden or unrelated report")
        } catch is CancellationError {}
    }
    #expect(await queries().isEmpty)
    do {
        _ = try await source.readCalls(item, in: report, visit: visit) { true }
        Issue.record("The fixture does not send a usage report")
    } catch {
        #expect(!(error is CancellationError))
    }
    let recorded = await queries()
    let query = try #require(recorded.first)
    #expect(recorded.count == 1)
    #expect(query.filter.map(\.key) == [.workspace, .chat, .toolTurn])
    #expect(query.filter.map(\.values) == [[visit.query.workspaceID], [visit.query.chatID], [turn.id]])
    #expect(query.fromMs == report.request.fromMs && query.toMs == turn.endMs + 1)
    #expect(await scene.setup.host.subscribes == watches)
    #expect(scene.setup.model.chat == nil)
}

@MainActor @Test(arguments: ["day", "agent", "connection", "visit"])
func a3818_dismissAndDiscardLateResponsesWithoutReplay(_ change: String) async throws {
    let scene = try await A3818Scene()
    defer { Task { await scene.setup.end() } }
    let source = try scene.sample(change: change)
    let visit = try #require(source.request(in: .gmt))
    let report = try await source.query(visit.query)
    let turn = try #require(report.turns.first)
    let item = try #require(AgentTurnCalls.Request(turn: turn, in: report))
    for _ in 0..<2 {
        do {
            _ = try await source.readCalls(item, in: report, visit: visit) { scene.visible }
            Issue.record("Presented a stale call report")
        } catch is CancellationError {}
    }
    #expect(scene.reads == [item])
}

#if os(macOS)
@MainActor @Test func a3818_showThenHideAnEmptyTurnWithoutAnotherRead() async throws {
    let scene = try await A3818Scene()
    defer { Task { await scene.setup.end() } }
    let source = try scene.sample()
    let panel = PhoneAgentTurns(source: source)
        .environment(\.scenePhase, .active).environment(\.timeZone, .gmt)
        .frame(width: PhoneTheme.Drawer.width)
    let (window, root) = PhoneSnapshot.laidOutView(of: panel, dynamicTypeSize: .large)
    defer { window.orderOut(nil) }
    func node(_ id: String) -> A3012Node? {
        root.layoutSubtreeIfNeeded()
        return a3012Nodes(root).first { $0.id == id }
    }
    func press(_ id: String) throws {
        let button = try #require(node(id))
        #expect(button.press())
    }
    await phoneEventually("closed until tapped") { node("inspect.turns") != nil }
    try press("inspect.turns")
    await phoneEventually("loaded the recorded turn") { node("agent.turns.calls") != nil }
    #expect(scene.reads.isEmpty)
    try press("agent.turns.calls")
    await phoneEventually("reported no ended calls") { node("agent.turns.calls.empty") != nil }
    #expect(scene.reads.count == 1)
    try press("agent.turns.calls")
    await phoneEventually("closed the call list") { node("agent.turns.calls.empty") == nil }
    #expect(scene.reads.count == 1 && node("agent.turns.detail") != nil)
}
#endif
