import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI
#if os(macOS)
import AppKit
#endif

@MainActor private func a3765Host(_ setup: A710Setup) throws -> PhoneHost {
    var host = try #require(setup.model.hosts.first)
    host.work.chats = []
    host.work.organizations = [.with { $0.organizationID = "org"; $0.gitLoginID = "login" }]
    host.work.projects[0].kind = .git
    host.work.projects[0].organizationID = "org"
    host.work.projects[0].originURL = "git@github.com:team/board.git"
    host.work.workspaces[0].branch = "topic"
    let url = "https://github.com/team/board/pull/449"
    var progress = BNWorkspaceProgress()
    progress.workspaceID = "ws-1"
    progress.stage = .inReview
    progress.left = [
        .with { $0.id = "pr_open"; $0.state = .done; $0.url = url },
        .with { $0.id = "ci"; $0.state = .notDone; $0.who = .github; $0.url = url; $0.text = "Queued" },
        .with { $0.id = "merge"; $0.state = .notDone; $0.url = url },
    ]
    host.work.progress[progress.workspaceID] = progress
    return host
}

@MainActor private func a3765Row(_ host: PhoneHost) throws -> PhoneDrawerRow {
    try #require(PhoneRoot.drawerRows(hosts: [host], facts: [:], now: Date()).first)
}

@MainActor @Test func a3765_pendingChecksBelongToOneCurrentReviewAndRetainedActionsExpire() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true)
    defer { Task { await setup.end() } }
    let connection = try #require(setup.model.connection(ofRecord: setup.record.id))
    let host = try a3765Host(setup)
    func source(_ host: PhoneHost) -> PhoneDrawerGroups {
        PhoneDrawerGroups(host, machine: "Home", connection: connection)
    }
    let shown = try a3765Row(host)
    let id = shown.workspace.id
    let ci = try #require(host.work.progress[id]?.left[1])
    #expect(shown.pendingChecks(shown.currentReview(in: [source(host)])))
    #expect(shown.stageAction?.detail == "Queued")
    #expect(shown.shipSheet(on: host) == .ship(.init(recordID: host.id, workspaceID: id)))
    #expect(!shown.pendingChecks(shown.currentReview(in: [source(host), source(host)])))
    #expect(!shown.pendingChecks(shown.currentReview(in: [PhoneDrawerGroups(host, machine: "Home", connection: nil)])))

    let changes: [(inout PhoneHost) -> Void] = [
        { $0.work.progress[id]?.left[1].who = .agent },
        { $0.work.progress[id]?.left[1].who = .you },
        { $0.work.progress[id]?.left[1].url = "" },
        { $0.work.progress[id]?.left[1].url = "https://github.com/team/board/pull/450" },
        { $0.work.progress[id]?.left[1].url = "https://github.com/team/other/pull/449" },
        { $0.work.progress[id]?.left[1].state = .done },
        { $0.work.progress[id]?.left[1].state = .unknown },
        { $0.work.progress[id]?.left.append(ci) },
        { $0.work.progress[id]?.left.remove(at: 1) },
        { $0.work.progress[id]?.left[0].state = .notDone },
        { $0.work.progress[id]?.left[2].state = .done },
        { $0.work.progress[id]?.stage = .readyToMerge },
        { $0.work.progress[id]?.workspaceID = "another" },
        { $0.work.projects[0].originURL = "git@github.com:team/other.git" },
        { $0.work.workspaces[0].branch = "" },
        { $0.work.workspaces.append(host.work.workspaces[0]) },
        { $0.work.projects.append(host.work.projects[0]) },
        { $0.work.organizations.append(host.work.organizations[0]) },
        { $0.catchingUp = true }, { $0.state = .disconnected },
    ]
    for (index, change) in changes.enumerated() {
        var changed = host
        change(&changed)
        let fresh = try a3765Row(changed)
        #expect(!fresh.pendingChecks(fresh.currentReview(in: [source(changed)])), "Case \(index)")
        #expect(shown.shipSheet(on: changed) == nil, "Case \(index)")
    }
    var changed = host
    changed.work.progress[id]?.left[1].who = .agent
    #expect(try a3765Row(changed).stageAction?.subtitle(pending: false) == "Checks need attention")
    changed = host
    changed.work.progress[id]?.left[1].url += "/checks"
    let checks = try a3765Row(changed)
    #expect(checks.pendingChecks(checks.currentReview(in: [source(changed)])))
    #expect(shown.shipSheet(on: changed) == nil)
    changed = host
    changed.host.epoch = (host.host.epoch ?? 0) &+ 1
    #expect(shown.currentReview(in: [source(changed)]) == nil && shown.shipSheet(on: changed) == nil)
    changed = host
    changed.record.firstHostID = "different"
    #expect(shown.currentReview(in: [source(changed)]) == nil && shown.shipSheet(on: changed) == nil)
    changed = host
    changed.work.workspaces[0].branch = "another"
    #expect(shown.shipSheet(on: changed) == nil)
}

#if os(macOS)
@MainActor @Test func a3765_reviewButtonDescribesPendingWithoutOpeningShipUntilPressed() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true)
    defer { Task { await setup.end() } }
    let host = try a3765Host(setup)
    let row = try a3765Row(host)
    let action = try #require(row.stageAction)
    let review = try #require(row.currentReview(in: PhoneDrawerGroups.live(setup.model)))
    var opened: [PhoneRootSheet] = []
    let button = PhoneDrawerStageButton(action: action, row: row, machine: "Home", review: review) {
        if let sheet = row.shipSheet(on: host) { opened.append(sheet) }
    }
    let (window, view) = PhoneSnapshot.laidOutView(of: button.frame(width: 220), dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    let node = try #require(a3012Nodes(view).first { $0.id == "drawer.stageAction." + row.id })
    #expect(node.object.accessibilityLabel?()?.contains("Checks pending") == true)
    #expect(node.object.accessibilityLabel?()?.contains("PR #449") == true)
    let preview = try phonePicture(PhoneWorkspacePreview(row: row, machine: "Home", review: review))
    #expect(preview.pixelsHigh > 0 && opened.isEmpty)
    #expect(node.press())
    #expect(opened == [.ship(.init(recordID: host.id, workspaceID: row.workspace.id))])
}
#endif
