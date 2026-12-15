import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@MainActor private final class A3950Visit {
    let setup: A710Setup
    let row: PhoneMachineRow
    let live: PhoneWorkspaceTurnsSource
    let request: PhoneModelSpendSource.Request
    let workspace: BNWorkspace
    var work: WorkState
    var now = Date(timeIntervalSince1970: 1_800_000_000)
    var visible = true
    var delay = false
    var held: CheckedContinuation<Void, Never>?
    var reads: [AgentTurnReport.Request] = []

    init() async throws {
        var snapshot = phoneSnapshot(workspace: BastionID.make(), chat: BastionID.make())
        snapshot.projects[0].projectID = BastionID.make()
        snapshot.projects[0].organizationID = BastionID.make()
        snapshot.projects[0].createdMs = 1
        snapshot.workspaces[0].projectID = snapshot.projects[0].projectID
        snapshot.workspaces[0].createdMs = 2
        snapshot.chats[0].createdMs = 3
        snapshot.chats[0].agent = "claude"
        snapshot.chats[0].state = .running
        snapshot.agents = AgentSamples.agents.filter { $0.agentID == "claude" }
        let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
        self.setup = setup
        await setup.host.set(snapshot: snapshot)
        setup.model.start()
        setup.model.setActive(true, chatID: nil)
        await phoneEventually("verified workspace and chat") {
            guard let host = setup.model.hosts.first else { return false }
            return host.state == .ready && !host.catchingUp && host.work.chats.count == 1
        }
        let record = setup.record
        let machine = PhoneMachineRow(recordID: record.id, machine: PhoneRoot.machine(of: record),
                                      address: PairingAddress.text(of: record.endpoint), link: .connected)
        row = machine
        let source = try #require(PhoneUsageSource.live(recordID: record.id, model: setup.model))
        let link = try #require(source.turns)
        live = link
        work = try #require(link.current(machine)?.work)
        workspace = snapshot.workspaces[0]
        request = .init(attempt: UUID(), id: try #require(source.models?.id), period: .today,
                        range: PhoneUsageRange(.today, now: now, timeZone: .gmt), zone: .gmt)
    }

    var source: PhoneWorkspaceTurnsSource {
        .init(link: live.link, projects: live.projects, current: { machine in
            guard self.live.current(machine) != nil else { return nil }
            return (self.work, self.now)
        }, turns: { try await self.read($0) }, calls: live.calls, preview: live.preview)
    }

    var section: PhoneWorkspaceTurns {
        .init(source: source, request: request, workspaces: [workspace.workspaceID: workspace],
              selected: { self.visible ? self.row : nil })
    }

    private func read(_ target: AgentTurnReport.Request) async throws -> AgentTurnReport {
        reads.append(target)
        if delay { await withCheckedContinuation { held = $0 } }
        let report = BNUsageReport.with {
            $0.rows = [.with {
                $0.chatID = target.chatID; $0.turnID = "measured"; $0.tsMs = target.toMs - 1; $0.turns = 1
                $0.keys = [target.workspaceID, target.chatID + "/measured", "completed", "missing", "reported"]
            }]
        }
        return try #require(AgentTurnReport(report, request: target, hostID: live.link.source.hostID))
    }
}

@MainActor @Test func a3950_priorChatsUseTheExactSpendIntervalAndLoseAccessWhenTheirOwnerChanges() async throws {
    let visit = try await A3950Visit()
    defer { Task { await visit.setup.end() } }
    let id = visit.workspace.workspaceID, range = visit.request.range, original = visit.work
    let task = try #require(AgentTurnReport.Request(chat: original.chats[0], fromMs: range.tokensFromMs, toMs: range.toMs))
    let section = visit.section
    #expect(task.createdMs < range.tokensFromMs && task.fromMs == range.tokensFromMs && task.toMs == range.toMs)
    #expect(section.current(task, in: id))
    #expect(section.view(id, visit: UUID(), expanded: { false }) == nil)
    #expect(PhoneUsageSource.live(recordID: visit.row.id, model: visit.setup.model, home: true)?.turns == nil)
    let mutations: [(inout WorkState) -> Void] = [
        { $0.projects[0].createdMs += 1 }, { $0.projects[0].organizationID = BastionID.make() },
        { $0.workspaces[0].createdMs += 1 }, { $0.workspaces[0].state = .archived },
        { $0.workspaces[0].projectID = BastionID.make() }, { $0.chats[0].createdMs += 1 },
        { $0.chats[0].workspaceID = BastionID.make() },
        { var duplicate = $0.chats[0]; duplicate.workspaceID = BastionID.make(); $0.chats.append(duplicate) }
    ]
    for mutate in mutations {
        mutate(&visit.work)
        #expect(!section.current(task, in: id))
        visit.work = original
    }
    visit.visible = false
    #expect(!section.current(task, in: id))
    visit.visible = true
    let now = visit.now
    visit.now = Calendar.current.date(byAdding: .day, value: 1, to: now) ?? .distantFuture
    #expect(!section.current(task, in: id))
    visit.now = now
    #expect(section.current(task, in: id))
    visit.setup.model.modelListsConnection[visit.row.id, default: 0] += 1
    #expect(!section.current(task, in: id) && visit.reads.isEmpty)
}

#if os(macOS)
import AppKit

@MainActor @Test func a3950_expansionIsLocalAndAClosedRowCannotReopenAfterALateRead() async throws {
    let visit = try await A3950Visit()
    defer {
        visit.held?.resume()
        Task { await visit.setup.end() }
    }
    let id = visit.workspace.workspaceID, chat = visit.work.chats[0].chatID
    let watches = await visit.setup.host.subscribes
    let spend = BNUsageReport.with {
        $0.rows = [.with {
            $0.keys = [id]; $0.turns = 1; $0.costReportedUsd = 5
            $0.inputNew.reported = 1; $0.inputNew.value = 600
            $0.cacheRead.reported = 1; $0.cacheWrite.reported = 1
            $0.output.reported = 1; $0.output.value = 250; $0.reasoning.reported = 1
        }]
    }
    let source = PhoneUsageSource(
        connectionID: visit.live.link.source.connection, now: visit.now, workspaces: [visit.workspace],
        limits: { _ in .init() }, tokens: { _ in spend },
        models: .init(id: visit.request.id, current: { true }, query: { _ in .init() }), turns: visit.source)
    let sheet = PhoneUsageSheet(machines: [visit.row], source: { _ in source },
                                changes: (model: visit.setup.model, visible: { visit.visible }))
        .environment(\.timeZone, .gmt)
        .environment(\.scenePhase, .active)
        .frame(width: 320)
    let (window, root) = PhoneSnapshot.laidOutView(of: sheet, dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    func node(_ id: String) -> A3012Node? {
        root.layoutSubtreeIfNeeded()
        return a3012Nodes(root).first { $0.id == id }
    }
    func tap(_ id: String) throws { try #require(node(id)?.press() == true, "Tap \(id)") }
    let read = "usage.turns.read." + chat
    await phoneEventually("explore workspace usage") { node("usage.workspace.explore") != nil }
    try tap("usage.workspace.explore")
    // At largest type the row is outside the lazy stack until the shortcut scrolls to it.
    await phoneEventually("the costliest workspace shortcut") { node("usage.workspace.top") != nil }
    try tap("usage.workspace.top")
    await phoneEventually("a workspace row") { node("usage.workspace.row.0") != nil }
    await phoneEventually("the current task and its live status") { node(read) != nil && node("usage.turns.running." + chat) != nil }
    #expect(visit.reads.isEmpty && node("agent.turns.detail") == nil)
    visit.delay = true
    try tap(read)
    await phoneEventually("a single requested report") { visit.held != nil }
    try tap("usage.workspace.row.0")
    await phoneEventually("the row closes") { node(read) == nil && node("usage.turns.hide") == nil }
    visit.held?.resume()
    visit.held = nil
    visit.delay = false
    try tap("usage.workspace.row.0")
    await phoneEventually("a new visit is idle") { node(read) != nil }
    #expect(node("agent.turns.detail") == nil && visit.reads.count == 1)
    try tap(read)
    await phoneEventually("explicit read on the new visit") { node("agent.turns.detail") != nil }
    #expect(visit.reads.count == 2 && visit.reads.allSatisfy {
        $0.fromMs == visit.request.range.tokensFromMs && $0.toMs == visit.request.range.toMs
    })
    #expect(node("agent.turns.preview.prompt") == nil)
    try tap("usage.refresh")
    await phoneEventually("a refreshed report even at the same time retires details") { node("agent.turns.detail") == nil }
    #expect(await visit.setup.host.subscribes == watches && visit.reads.count == 2)
}
#endif
