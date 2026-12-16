import Foundation
import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

#if os(macOS)
import AppKit
#endif

@MainActor private func a4365Snapshot() -> BNHostSnapshot {
    var data = phoneSnapshot(workspace: BastionID.make(), chat: BastionID.make(), lastSeq: 2)
    data.projects[0].kind = .git
    data.projects[0].createdMs = 1
    data.workspaces[0].createdMs = 2
    data.agents = AgentSamples.agents
    data.chats[0].agent = "claude"
    data.chats[0].createdMs = 3
    data.chats[0].activeMs = 5000
    data.chats[0].lastTurn = .with { $0.status = .completed; $0.seq = 2; $0.completedMs = 5000 }
    data.workspaceProgress = [.with {
        $0.workspaceID = data.workspaces[0].workspaceID
        $0.stage = .building
        $0.waitsOn = .idle
        $0.updatedMs = 6000
        $0.linesAdded = 18
        $0.linesRemoved = 4
    }]
    var other = data.workspaces[0]
    other.workspaceID = BastionID.make()
    data.workspaces.append(other)
    var unrelated = data.workspaceProgress[0]
    unrelated.workspaceID = other.workspaceID
    unrelated.linesAdded = 700
    data.workspaceProgress.append(unrelated)
    return data
}

@MainActor @Test func a4365_onlyTheFinishedAgentsWorkspaceShowsItsVerifiedChanges() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
    defer { Task { await setup.end() } }
    let model = setup.model
    let controls = PhoneAgentControls(model)
    let snapshot = a4365Snapshot()
    let key = PhoneGitKey(recordID: setup.record.id, workspaceID: snapshot.workspaces[0].workspaceID)
    await setup.host.set(snapshot: snapshot)
    model.start()
    model.setActive(true, chatID: nil)
    setup.notifier.sceneChanged(active: true)
    await phoneEventually("Current report") {
        model.hosts.first?.work.progress[key.workspaceID] != nil && model.hosts.first?.catchingUp == false
    }
    let route = PhoneAgentApproval.Route(notifier: setup.notifier) { true }
    func inspect() throws -> (PhoneAgentDetails.Agent, PhoneToolAccess.Source) {
        let rows = PhoneRoot.drawerRows(hosts: model.hosts, facts: [:], now: Date())
        let home = PhoneHomeValues.of(rows: rows, needsYou: 0, machines: [])
        let row = try #require(rows.first { $0.workspace.id == key.workspaceID })
        let details = controls.details(in: home)
        let agent = try #require(details.agents(row).first)
        let family = try #require(PhoneAgentFamily(agent.target, in: details))
        let access = try #require(controls.toolAccess(family.id, in: home) { true })
        return (agent, access)
    }
    let watches = await setup.host.subscribes
    let (agent, access) = try inspect()
    func original() -> String? { agent.workspaceChanges(access, route: route) }
    #expect(original() == "18 added, 4 removed")
    #expect(agent.workspaceChanges(access, route: .init(notifier: setup.notifier) { false }) == nil)
    #if os(macOS)
    do {
        let view = PhoneAgentContext(agent: agent, model: nil, access: access)
            .environment(\.phoneAgentApproval, route)
            .frame(width: 284)
        let (window, root) = PhoneSnapshot.laidOutView(of: view, dynamicTypeSize: PhoneTheme.largestTextSize)
        defer { window.orderOut(nil) }
        let nodes = a3012Nodes(root)
        #expect(nodes.contains { $0.id == "inspect.lastTurn" })
        let field = try #require(nodes.first { $0.id == "inspect.workspaceChanges" })
        #expect(field.object.accessibilityLabel?() == "Workspace changes")
        #expect(field.object.accessibilityValueDescription?() == "18 added, 4 removed")
    }
    #endif

    model.gitWatchers[key] = 1
    #expect(original() == nil)
    var git = BNGitState.with {
        $0.branch = snapshot.workspaces[0].branch
        $0.ahead = 1
        $0.linesAdded = 18
        $0.linesRemoved = 4
    }
    model.gits[key] = PhoneGit(state: git)
    #expect(original() == "18 added, 4 removed")
    git.linesRemoved += 1
    model.gits[key] = PhoneGit(state: git)
    #expect(original() == nil)
    model.gitWatchers[key] = nil
    #expect(original() == "18 added, 4 removed")

    func update(_ report: BNWorkspaceProgress) async throws -> String? {
        try await setup.host.pushHostEvent(.with { $0.workspaceProgressUpserted = report })
        await phoneEventually("Progress changed") { model.hosts.first?.work.progress[key.workspaceID] == report }
        let (current, context) = try inspect()
        return current.workspaceChanges(context, route: route)
    }
    var report = snapshot.workspaceProgress[0]
    report.updatedMs = 4000
    #expect(try await update(report) == nil)
    report.updatedMs = 6000
    report.clearLinesAdded()
    #expect(try await update(report) == nil)
    report.linesAdded = 0
    report.clearLinesRemoved()
    #expect(try await update(report) == nil)
    report.linesRemoved = 0
    #expect(try await update(report) == "0 added, 0 removed")
    #expect(original() == nil)
    #expect(try await update(snapshot.workspaceProgress[0]) == "18 added, 4 removed")
    #expect(await setup.host.subscribes == watches)
    var waiting = snapshot.chats[0]
    waiting.state = .requiresAction
    waiting.pendingApprovals = 1
    try await setup.host.pushHostEvent(.with { $0.chatUpserted = waiting })
    await phoneEventually("Approval") { model.hosts.first?.work.chats.first == waiting }
    // A710 watches this chat to prepare the approval notification.
    let approvalWatch = "session:\(waiting.chatID)"
    await phoneEventually("Approval notification watch") { await setup.host.subscribes.contains(approvalWatch) }
    #expect(original() == nil)
    let (pending, pendingAccess) = try inspect()
    #expect(pending.workspaceChanges(pendingAccess, route: route) == nil)
    try await setup.host.pushHostEvent(.with { $0.chatUpserted = snapshot.chats[0] })
    await phoneEventually("Finished again") { original() != nil }

    var moved = snapshot.workspaces[0]
    moved.moveID = BastionID.make()
    try await setup.host.pushHostEvent(.with { $0.workspaceUpserted = moved })
    await phoneEventually("Moving") { original() == nil }
    try await setup.host.pushHostEvent(.with { $0.workspaceUpserted = snapshot.workspaces[0] })
    await phoneEventually("Returned") { original() != nil }
    var replacement = snapshot.projects[0]
    replacement.createdMs += 1
    try await setup.host.pushHostEvent(.with { $0.projectUpserted = replacement })
    await phoneEventually("Replaced project") { original() == nil }
    try await setup.host.pushHostEvent(.with { $0.projectUpserted = snapshot.projects[0] })
    await phoneEventually("Original project") { original() != nil }
    #expect(await setup.host.subscribes == watches + [approvalWatch])
    #expect(await setup.host.commands.allSatisfy { if case .setPresence = $0 { true } else { false } })
    #expect(model.chat == nil && model.gitWatchers.isEmpty)
    await setup.host.dropAll()
    await phoneEventually("The old visit is no longer connected") { original() == nil }
}
