import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor private func a4526Setup() async throws -> A710Setup {
    let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
    var snapshot = phoneSnapshot(lastSeq: 1)
    snapshot.organizations = [.with { $0.organizationID = "org"; $0.gitLoginID = "login" }]
    snapshot.projects[0].kind = .git
    snapshot.projects[0].originURL = "git@github.com:team/board.git"
    snapshot.projects[0].organizationID = "org"
    snapshot.projects[0].createdMs = 1
    snapshot.workspaces[0].createdMs = 2
    let url = "https://github.com/team/board/pull/42"
    var progress = BNWorkspaceProgress()
    progress.workspaceID = snapshot.workspaces[0].workspaceID
    progress.stage = .inReview
    progress.updatedMs = 3
    progress.left = [
        .with { $0.id = "pr_open"; $0.state = .done; $0.url = url },
        .with {
            $0.id = "ci"
            $0.state = .notDone
            $0.who = .agent
            $0.url = "https://ci.invalid/jobs/7"
            $0.text = "Untrusted check name"
        },
        .with { $0.id = "merge"; $0.state = .notDone; $0.who = .you; $0.url = url }
    ]
    snapshot.workspaceProgress = [progress]
    await setup.host.set(snapshot: snapshot)
    setup.model.start()
    setup.model.setActive(true, chatID: nil)
    await phoneEventually("current review") {
        setup.model.agentSource(on: setup.record.id) != nil
            && setup.model.hosts.first?.work.progress[progress.workspaceID] == progress
    }
    return setup
}

@MainActor private func a4526Row(_ host: PhoneHost) throws -> PhoneDrawerRow {
    try #require(PhoneRoot.drawerRows(hosts: [host], facts: [:], now: .now).first)
}

@MainActor @Test func a4526_onlyOneFailedCheckOnTheCanonicalReviewGetsTheShortcut() async throws {
    let setup = try await a4526Setup()
    defer { Task { await setup.end() } }
    let host = try #require(setup.model.hosts.first)
    let row = try a4526Row(host)
    let id = row.workspace.id
    let sources = PhoneDrawerGroups.live(setup.model)
    let target = try #require(PhoneHomeReview(row, in: sources))
    #expect(!target.checksPending && row.review?.checksFailed == true)
    #expect(row.stageAction?.detail == "Checks need attention")
    #expect(target.failedChecksSheet(in: setup.model) == .ship(.init(recordID: host.id, workspaceID: id)))
    #expect(PhoneHomeReview(row, in: sources + sources) == nil)
    let original = try #require(host.work.progress[id])
    var pending = host
    pending.work.progress[id]?.left[1].who = .github
    pending.work.progress[id]?.left[1].url = original.left[0].url
    let queued = try a4526Row(pending)
    #expect(queued.pendingChecks(queued.currentReview(in: sources)) && queued.review?.checksFailed == false)
    #expect(target.sheet(on: pending) == nil)
    let malformed: [(inout BNWorkspaceProgress) -> Void] = [
        { $0.left.append(original.left[1]) }, { $0.left.append(original.left[0]) },
        { $0.left.append(original.left[2]) }, { $0.left.remove(at: 1) },
        { $0.left[0].state = .notDone }, { $0.left[2].state = .done },
        { $0.left[1].state = .done }, { $0.left[1].state = .unknown },
        { $0.left[1].who = .you }, { $0.left[1].who = .unspecified },
        { $0.left[0].url = "" }, { $0.left[2].url = "" },
        { $0.left[2].url += "?branch=other" }, { $0.left[0].url = "https://github.com/team/other/pull/42" },
        { $0.left[2].url = "https://github.com/team/board/pull/43" }, { $0.stage = .closed },
        { $0.left.append(.with { $0.id = "questions"; $0.state = .notDone }) }
    ]
    for (index, change) in malformed.enumerated() {
        var changed = host
        var update = original
        change(&update)
        changed.work.progress[id] = update
        let other = try a4526Row(changed)
        #expect(other.review?.checksFailed != true, "Case \(index)")
        #expect(target.sheet(on: changed) == nil, "Case \(index)")
    }
    var replaced = host
    replaced.work.projects[0].createdMs += 1
    #expect(target.sheet(on: replaced) == nil)
    replaced = host
    replaced.work.workspaces[0].branch = "another"
    #expect(target.sheet(on: replaced) == nil)
    replaced = host
    replaced.work.progress[id]?.updatedMs += 1
    #expect(target.sheet(on: replaced) == nil)
    var approval = try #require(host.work.chats.first)
    approval.pendingApprovals = 1
    try await setup.host.pushHostEvent(.with { $0.chatUpserted = approval })
    await phoneEventually("approval supersedes CI") { target.failedChecksSheet(in: setup.model) == nil }
    let busy = try a4526Row(try #require(setup.model.hosts.first))
    #expect(busy.workspace.state == .needsYou && busy.stageAction == nil)
    #expect(await setup.answers().isEmpty)
}

#if os(macOS)
import AppKit

@MainActor @Test func a4526_statusOffersOnlyShipAndDeclinesRetainedControls() async throws {
    let setup = try await a4526Setup()
    defer { Task { await setup.end() } }
    let model = setup.model
    let row = try a4526Row(try #require(model.hosts.first))
    let values = PhoneDrawerValues(rows: [row], pinned: [row.id], groupHosts: PhoneDrawerGroups.live(model))
    var selected = true
    var sheets: [PhoneRootSheet] = []
    let actions = PhoneDrawerActions(
        workspaceAction: { action, row, source in
            guard case .ship = action, let host = row.currentHost(source, in: model),
                  let sheet = row.shipSheet(on: host) else { Issue.record("Unexpected action"); return }
            sheets.append(sheet)
        },
        canOpenPlaces: { selected },
        searchActions: PhoneDrawerActionSearch(model: model, talkReady: { false }, start: { _ in Issue.record("Started workspace") }))
    let drawer = PhoneDrawer(values: values, actions: actions)
        .frame(width: PhoneTheme.Drawer.width)
        .environment(\.scenePhase, .active)
    let (window, root) = PhoneSnapshot.laidOutView(of: drawer, dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    let nodes = a3012Nodes(root).filter { $0.id == "drawer.stageAction." + row.id }
    let button = try #require(nodes.first)
    let spoken = try #require(button.object.accessibilityLabel?() ?? nil)
    #expect(nodes.count == 1 && spoken.contains("PR #42") && spoken.contains("Checks need attention"))
    #expect(!spoken.contains("pending") && !spoken.contains("Untrusted") && !spoken.contains("ci.invalid"))
    #expect(sheets.isEmpty && model.gitWatchers.isEmpty)
    selected = false
    _ = button.press()
    #expect(sheets.isEmpty)
    selected = true
    try #require(button.press())
    #expect(sheets == [.ship(.init(recordID: row.recordID, workspaceID: row.workspace.id))])
    model.modelListsConnection[setup.record.id, default: 0] += 1
    _ = button.press()
    #expect(sheets.count == 1 && model.gitWatchers.isEmpty)
    let sent = await setup.host.commands.filter { if case .setPresence = $0 { false } else { true } }
    #expect(sent.isEmpty)
}
#endif
