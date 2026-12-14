import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI
#if os(macOS)
import AppKit
#endif

@MainActor private func a3769Setup() async throws -> A710Setup {
    var snapshot = phoneSnapshot(workspace: BastionID.make(), chat: BastionID.make())
    snapshot.projects[0].kind = .git
    snapshot.projects[0].organizationID = BastionID.make()
    snapshot.projects[0].createdMs = 1
    snapshot.workspaces[0].createdMs = 2
    snapshot.agents = AgentSamples.agents.filter { $0.agentID == "claude" }
    snapshot.chats[0].agent = "claude"
    snapshot.chats[0].createdMs = 3
    var child = snapshot.chats[0]
    child.parentChatID = child.chatID
    child.chatID = BastionID.make()
    child.title = "Helper"
    child.createdMs = 4
    snapshot.chats.append(child)
    let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
    await setup.host.set(snapshot: snapshot)
    setup.model.start()
    setup.model.setActive(true, chatID: nil)
    setup.notifier.sceneChanged(active: true)
    await phoneEventually("current Mac") { setup.model.hosts.first?.state == .ready && setup.model.hosts.first?.catchingUp == false }
    return setup
}

@MainActor @Observable private final class A3769Selection {
    let controls: PhoneAgentControls
    var selected = true
    var date = Date(timeIntervalSince1970: 1_800_000_000)
    var requests: [AgentTurnReport.Request] = []

    init(_ setup: A710Setup) { controls = PhoneAgentControls(setup.model) }

    func source(_ host: PhoneHost, child: Bool) throws -> PhoneAgentTurnsSource {
        let rows = PhoneRoot.drawerRows(hosts: [host], facts: [:], now: Date())
        let home = PhoneHomeValues.of(rows: rows, needsYou: 0, machines: [])
        let row = try #require(rows.first)
        let details = controls.details(in: home)
        let item = try #require(details.agents(row).first { $0.chat.parentID.isEmpty != child })
        let family = try #require(PhoneAgentFamily(item.target, in: details))
        let access = try #require(controls.toolAccess(family.id, in: home) { self.selected })
        return try #require(controls.recordedTurns(access))
    }

    func sample(_ host: PhoneHost) throws -> PhoneAgentTurnsSource {
        let live = try source(host, child: false)
        let chat = try #require(host.work.chats.first { $0.chatID == live.agent.target.id.chatID })
        let id = live.machine.source.hostID
        return PhoneAgentTurnsSource(agent: live.agent, machine: live.machine, current: {
            self.selected ? (chat, self.date) : nil
        }, query: { try await self.report($0, host: id) })
    }

    private func report(_ query: AgentTurnReport.Request, host: String) throws -> AgentTurnReport {
        requests.append(query)
        if requests.count == 1 { throw CommandError(code: .invalidArgument, message: "Private host details") }
        var report = BNUsageReport()
        if requests.count > 2 {
            report.rows = [.with {
                $0.chatID = query.chatID
                $0.turnID = "turn"
                $0.keys = [query.workspaceID, query.chatID + "/turn", "max_turns", "reported", "missing"]
                $0.tsMs = query.toMs - 1
                $0.turns = 1
            }]
        }
        if requests.count == 4 { selected = false }
        return try #require(AgentTurnReport(report, request: query, hostID: host))
    }
}

@MainActor @Test func a3769_oneUserReadOnlyForTheCurrentChildOnTheRightMac() async throws {
    let setup = try await a3769Setup()
    defer { Task { await setup.end() } }
    let host = try #require(setup.model.hosts.first)
    let view = A3769Selection(setup)
    let source = try view.source(host, child: true)
    let lead = try view.source(host, child: false)
    let zone = try #require(TimeZone(identifier: "Asia/Kathmandu"))
    let request = try #require(source.request(in: zone))
    #expect(request.query.chatID != lead.agent.target.id.chatID)
    #expect(request.query.chatID == source.agent.target.id.chatID)
    #expect(!lead.valid(request, in: zone) && !source.valid(request, in: .gmt))
    func reads() async -> [BNUsageQuery] {
        await setup.host.commands.compactMap { command in
            if case .usageQuery(let query) = command { return query }
            return nil
        }
    }
    #expect(await reads().isEmpty)
    view.selected = false
    #expect(await source.read(request) == nil)
    #expect(await reads().isEmpty)
    view.selected = true
    let response = await source.read(request)
    guard case .failure(let issue) = response else { Issue.record("Expected a scripted refusal"); return }
    #expect(!issue.message.isEmpty)
    let range = PhoneUsageRange(.today, now: setup.model.hostNow(of: host.id), timeZone: zone)
    #expect(request.query.fromMs == range.tokensFromMs && request.query.toMs <= range.toMs)
    let queries = await reads()
    let query = try #require(queries.first)
    #expect(queries.count == 1 && query.fromMs == request.query.fromMs && query.toMs == request.query.toMs)
    #expect(query.filter.map(\.key) == [.workspace, .chat])
    #expect(query.filter.map(\.values) == [[source.agent.target.id.workspaceID], [source.agent.target.id.chatID]])
    #expect(query.groupBy == [.workspace, .turn, .turnStatus, .costReported, .durationReported])
    setup.model.modelListsConnection[host.id, default: 0] += 1
    #expect(await source.read(request) == nil)
    #expect(await reads().count == 1)
    #expect(await setup.host.commands.allSatisfy { if case .listChatTools = $0 { false } else { true } })
    #expect(setup.model.chat == nil)
}

@MainActor @Test func a3769_todayStaysBoundedAndExpiryDiscardsReplies() async throws {
    let setup = try await a3769Setup()
    defer { Task { await setup.end() } }
    let view = A3769Selection(setup)
    let source = try view.sample(#require(setup.model.hosts.first))
    let request = try #require(source.request(in: .gmt))
    let date = view.date
    view.date.addTimeInterval(30)
    #expect(source.valid(request, in: .gmt))
    #expect(request.query.toMs == UInt64(date.timeIntervalSince1970 * 1000))
    view.date = date.addingTimeInterval(-30)
    #expect(!source.valid(request, in: .gmt))
    view.date = date.addingTimeInterval(86_400)
    #expect(!source.valid(request, in: .gmt))
    #expect(await source.read(request) == nil)
    #expect(view.requests.isEmpty)
    view.date = date
    for _ in 1...3 { _ = await source.read(request) }
    #expect(await source.read(request) == nil)
    #expect(view.requests.count == 4 && !view.selected)
}

#if os(macOS)
@MainActor @Test func a3769_tapRetryRefreshAndInvalidateANarrowTimeline() async throws {
    let setup = try await a3769Setup()
    defer { Task { await setup.end() } }
    let selection = A3769Selection(setup)
    let source = try selection.sample(#require(setup.model.hosts.first))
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
    func spoken(_ id: String) throws -> String {
        let item = try #require(node(id))
        if let label = item.object.accessibilityLabel?(), !label.isEmpty { return label }
        let value = NSSelectorFromString("accessibilityValue")
        let object = try #require(item.object as? NSObject)
        guard object.responds(to: value) else { return "" }
        return object.perform(value)?.takeUnretainedValue() as? String ?? ""
    }
    await phoneEventually("closed until tapped") { node("inspect.turns") != nil }
    #expect(selection.requests.isEmpty && node("agent.turns.total") == nil)
    try press("inspect.turns")
    await phoneEventually("old Mac") { node("inspect.turns.retry") != nil }
    let error = try spoken("inspect.turns.error")
    #expect(error.contains("Update this Mac") && !error.contains("Private"))
    try press("inspect.turns.retry")
    await phoneEventually("honest empty") { node("agent.turns.empty") != nil }
    #expect(selection.requests.count == 2)
    try press("inspect.turns.refresh")
    await phoneEventually("recorded outcome") { node("agent.turns.detail") != nil }
    let text = try spoken("agent.turns.detail")
    #expect(text.contains("Turn limit reached") && text.contains("$0.00") && text.contains("Duration unavailable"))
    #expect(selection.requests.count == 3)
    selection.selected = false
    await phoneEventually("discard on deselection") { node("agent.turns.total") == nil && node("inspect.turns.refresh") == nil }
    #expect(selection.requests.count == 3)
}
#endif
