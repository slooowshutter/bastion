import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI
#if os(macOS)
import AppKit
#endif

@MainActor @Observable private final class A4152Scene {
    let setup: A710Setup
    let controls: PhoneAgentControls
    var selected = true
    var visible = true
    var checks = 0

    private init(_ setup: A710Setup) {
        self.setup = setup
        controls = PhoneAgentControls(setup.model)
    }

    static func make() async throws -> A4152Scene {
        let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
        var snapshot = phoneSnapshot(workspace: BastionID.make(), chat: BastionID.make(), lastSeq: 2)
        snapshot.projects[0].kind = .git
        snapshot.projects[0].organizationID = BastionID.make()
        snapshot.projects[0].createdMs = 1
        snapshot.workspaces[0].createdMs = 2
        snapshot.agents = AgentSamples.agents.filter { $0.agentID == "claude" }
        snapshot.chats[0].agent = "claude"
        snapshot.chats[0].createdMs = 3
        snapshot.chats[0].activeMs = 10
        var child = snapshot.chats[0]
        child.parentChatID = child.chatID
        child.chatID = BastionID.make()
        child.title = "Helper"
        child.createdMs = 4
        snapshot.chats.append(child)
        await setup.host.set(snapshot: snapshot)
        setup.model.start()
        setup.model.setActive(true, chatID: nil)
        setup.notifier.sceneChanged(active: true)
        await phoneEventually("verified family") { setup.model.agentSource(on: setup.record.id) != nil }
        return A4152Scene(setup)
    }

    func inspection(child: Bool = false) throws -> (PhoneAgentBranchSource, PhoneAgentFamily) {
        let rows = PhoneRoot.drawerRows(hosts: setup.model.hosts, facts: [:], now: Date())
        let home = PhoneHomeValues.of(rows: rows, needsYou: 0, machines: [])
        let details = controls.details(in: home)
        let row = try #require(rows.first)
        let agent = try #require(details.agents(row).first { $0.chat.parentID.isEmpty != child })
        let family = try #require(PhoneAgentFamily(agent.target, in: details))
        let access = try #require(controls.toolAccess(family.id, in: home) { self.selected })
        let turns = try #require(controls.recordedTurns(access))
        let route = PhoneAgentApproval.Route(notifier: setup.notifier) { self.visible }
        return (try #require(PhoneAgentBranchSource(turns, family: family, access: access, route: route)), family)
    }

    func reads() async -> [BNUsageQuery] {
        await setup.host.commands.compactMap { if case .usageQuery(let body) = $0 { body } else { nil } }
    }

    func sample(_ request: AgentBranchReport.Request) throws -> AgentBranchReport {
        checks += 1
        let query = try #require(request.query)
        let space = try #require(query.filter.first(where: { $0.key == .workspace })?.values.first)
        var usage = BNUsageReport()
        usage.rows = request.chatIDs.map { id in
            .with {
                $0.chatID = id
                $0.turnID = "turn"
                $0.keys = [space, id + "/turn", "completed", id == request.rootID ? "reported" : "missing", "reported"]
                $0.tsMs = query.toMs - 1
                $0.turns = 1
                $0.durationMs = 10
            }
        }
        return try #require(AgentBranchReport(usage, request: request, hostID: phoneTestHostID))
    }

    func publish(_ chat: BNChat) async throws {
        try await setup.host.pushHostEvent(.with { $0.chatUpserted = chat })
        await phoneEventually("updated branch") { self.setup.model.hosts.first?.work.chats.contains(chat) == true }
    }
}

@MainActor @Test func a4152_onlyOneExplicitReadBoundToTheSelectedBranchAndGeneration() async throws {
    let scene = try await A4152Scene.make()
    defer { Task { await scene.setup.end() } }
    let (parent, family) = try scene.inspection()
    let (child, subfamily) = try scene.inspection(child: true)
    let request = try #require(parent.request(in: .gmt))
    let own = try #require(child.request(in: .gmt))
    #expect(request.query.chatIDs == [family.id.target.chat.id, subfamily.id.target.chat.id])
    #expect(own.query.chatIDs == [subfamily.id.target.chat.id])
    #expect(!child.valid(request, in: .gmt))
    let otherZone = try #require(TimeZone(identifier: "Asia/Kathmandu"))
    #expect(!parent.valid(request, in: otherZone))
    #expect(await parent.read(request, visible: { false }) == nil)
    scene.selected = false
    #expect(await parent.read(request, visible: { true }) == nil)
    scene.selected = true
    #expect(await scene.reads().isEmpty)
    let watches = await scene.setup.host.subscribes
    let answer = await parent.read(request, visible: { true })
    guard case .failure(let issue) = answer else { Issue.record("Expected an unavailable scripted report"); return }
    #expect(issue.message.contains("verified usage"))
    let reads = await scene.reads()
    let expected = try #require(request.query.query)
    #expect(reads == [expected])
    #expect(await scene.setup.host.subscribes == watches)
    scene.setup.model.modelListsConnection[scene.setup.record.id, default: 0] += 1
    #expect(await parent.read(request, visible: { true }) == nil)
    #expect(await scene.reads() == reads)
    #expect(scene.setup.model.chat == nil)
}

@MainActor @Test func a4152_discardAnswersOnADifferentVisitOrExpandedFamilyAndANewerTurn() async throws {
    let scene = try await A4152Scene.make()
    defer { Task { await scene.setup.end() } }
    var (source, _) = try scene.inspection()
    let (child, _) = try scene.inspection(child: true)
    let request = try #require(source.request(in: .gmt))
    let leaf = try #require(child.request(in: .gmt))
    source.query = { query in
        scene.visible = false
        return try scene.sample(query)
    }
    #expect(await source.read(request, visible: { true }) == nil)
    scene.visible = true
    var sibling = try #require(scene.setup.model.hosts.first?.work.chats.first { !$0.parentChatID.isEmpty })
    sibling.chatID = BastionID.make()
    sibling.title = "Second helper"
    try await scene.publish(sibling)
    #expect(!source.valid(request, in: .gmt) && !child.valid(leaf, in: .gmt))
    #expect(await source.read(request, visible: { true }) == nil)
    #expect(scene.checks == 1)

    var (fresh, _) = try scene.inspection()
    let next = try #require(fresh.request(in: .gmt))
    fresh.query = { query in
        var updated = sibling
        updated.lastSeq += 1
        updated.state = .running
        updated.turnStartedMs = 20
        try await scene.publish(updated)
        return try scene.sample(query)
    }
    #expect(await fresh.read(next, visible: { true }) == nil)
    #expect(scene.checks == 2 && !fresh.valid(next, in: .gmt))
    #expect(await scene.reads().isEmpty)
}

#if os(macOS)
@MainActor @Test func a4152_tapShowsOwnAndChildUsageWithoutPricingMissingTurnsOrReplaying() async throws {
    let scene = try await A4152Scene.make()
    defer { Task { await scene.setup.end() } }
    let (live, family) = try scene.inspection()
    var source = live
    source.query = { try scene.sample($0) }
    let helper = try #require(family.members.first { !$0.chat.parentID.isEmpty })
    let panel = PhoneAgentBranchUsage(source: source, family: family)
        .environment(\.scenePhase, .active).environment(\.timeZone, .gmt)
        .frame(width: PhoneTheme.Drawer.width)
    let (window, root) = PhoneSnapshot.laidOutView(of: panel, dynamicTypeSize: .large)
    defer { window.close() }
    @MainActor func node(_ id: String) -> A3012Node? {
        root.layoutSubtreeIfNeeded()
        return a3012Nodes(root).first { $0.id == "inspect.usage" + id }
    }
    await phoneEventually("check usage ready") { node("")?.object.isAccessibilityEnabled?() == true }
    #expect(scene.checks == 0 && node(".agent") == nil)
    try #require(node("")?.press() == true)
    await phoneEventually("agent and branch totals") { node(".branch") != nil }
    let own = node(".agent")?.object.accessibilityLabel?() ?? ""
    let branch = node(".branch")?.object.accessibilityLabel?() ?? ""
    let child = node(".member." + helper.chat.id)?.object.accessibilityLabel?() ?? ""
    #expect(own.contains("1 reported turn") && own.contains("10 ms") && own.contains(WorkspaceSpend.reportedDollars(0)))
    #expect(branch.contains("2 reported turns") && branch.contains("20 ms") && branch.contains("Cost not reported"))
    #expect(child.contains("Helper") && child.contains("Cost not reported"))
    scene.selected = false
    await phoneEventually("clear stale report") { node(".agent") == nil && node(".branch") == nil }
    scene.selected = true
    #expect(node(".agent") == nil && scene.checks == 1 && !window.isVisible)
    #expect(await scene.reads().isEmpty)
}
#endif
