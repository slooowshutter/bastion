import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@MainActor private func a3236Host(_ id: String = "home", _ workspace: String = "ws-glossary") throws -> PhoneHost {
    var host = NeedsYouChiefSample.host
    host.record.id = id
    host.record.firstHostID = "paired-" + id
    host.work.chief = ChiefState()
    host.work.organizations = [.with { $0.organizationID = "org"; $0.gitLoginID = "login" }]
    host.work.projects = [.with {
        $0.projectID = "project"
        $0.organizationID = "org"
        $0.kind = .git
        $0.originURL = PhoneShipSample.repository
    }]
    host.work.workspaces = [.with {
        $0.workspaceID = workspace
        $0.projectID = "project"
        $0.name = "Example"
        $0.branch = "topic"
        $0.state = .ready
    }]
    let sample = NeedsYouFixture.progress(nowMs: NeedsYouFixture.updatedMs)
    host.work.progress[workspace] = try #require(sample.first { $0.workspaceID == workspace })
    return host
}

@MainActor private func a3236Row(_ host: PhoneHost) throws -> PhoneDrawerRow {
    try #require(PhoneRoot.drawerRows(hosts: [host], facts: [:], now: Date()).first)
}

@MainActor @Test func a3236_drawerActionOpensOnlyShipOnTheSelectedMac() throws {
    for (workspace, title) in [("ws-images", "Create PR"), ("ws-glossary", "Merge"), ("ws-admin", "PR #212")] {
        let home = try a3236Host("home", workspace)
        let office = try a3236Host("office", workspace)
        let row = try a3236Row(office)
        let action = try #require(row.stageAction)
        #expect(action.title == title)
        #expect(row.shipSheet(on: home) == nil)
        #expect(row.shipSheet(on: office) == .ship(.init(recordID: "office", workspaceID: workspace)))
        if workspace == "ws-admin" { #expect(action.detail == "+412 −18") }
    }
    let review = try a3236Row(a3236Host("other", "ws-f1"))
    #expect(review.stageAction?.detail == "3 checks run")
    for workspace in ["ws-cap", "ws-ide", "ws-voice"] {
        let inactive = try a3236Row(a3236Host("home", workspace))
        #expect(inactive.stageAction == nil)
    }
}

@MainActor @Test func a3236_staleClaimsAndReplacedTargetsCannotOpen() throws {
    let host = try a3236Host()
    let shown = try a3236Row(host)
    let id = shown.workspace.id
    let progress = try #require(host.work.progress[id])
    let ci = try #require(progress.left.firstIndex { $0.id == "ci" })
    let changes: [(inout PhoneHost) -> Void] = [
        { $0.catchingUp = true }, { $0.state = .disconnected }, { $0.record.firstHostID = nil },
        { $0.work.progress[id] = nil }, { $0.work.progress[id]?.workspaceID = "wrong" },
        { $0.work.progress[id]?.stage = .closed }, { $0.work.progress[id]?.stage = .UNRECOGNIZED(100) },
        { $0.work.progress[id]?.left[ci].state = .notDone }, { $0.work.progress[id]?.left[ci].state = .unknown },
        { $0.work.projects[0].kind = .folder }, { $0.work.projects[0].originURL = "" },
        { $0.work.organizations[0].gitLoginID = "" }, { $0.work.workspaces[0].state = .moving },
    ]
    for change in changes {
        var changed = host
        change(&changed)
        let fresh = try a3236Row(changed)
        #expect(fresh.stageAction == nil)
        #expect(shown.shipSheet(on: changed) == nil)
    }
    var changed = host
    changed.work.projects[0].originURL += "-replacement"
    #expect(shown.shipSheet(on: changed) == nil)
    changed = host
    changed.work.chats = [.with { $0.workspaceID = id; $0.state = .running }]
    #expect(shown.shipSheet(on: changed) == nil)
    let running = try a3236Row(changed)
    #expect(running.stageAction == nil)
}

@MainActor @Test func a3236_onlyKnownReviewReferencesAndCheckEvidenceAreShown() throws {
    let id = "ws-f1"
    var host = try a3236Host("home", id)
    let shown = try a3236Row(host)
    var progress = try #require(host.work.progress[id])
    progress.left.removeAll { $0.id == "ci" }
    host.work.progress[id] = progress
    let current = try a3236Row(host)
    #expect(current.stageAction?.detail == "")
    #expect(shown.shipSheet(on: host) == nil)
    progress.left.removeAll { $0.id == "pr_open" || $0.id == "merge" }
    progress.left.append(.with { $0.id = "merge"; $0.state = .notDone })
    host.work.progress[id] = progress
    let noReference = try a3236Row(host)
    #expect(noReference.stageAction == nil)
}

@MainActor @Test func a3236_narrowButtonOpensOneSheetAtBothTextSizes() throws {
    let host = try a3236Host("office", "ws-images")
    let row = try a3236Row(host)
    let action = try #require(row.stageAction)
    for size: DynamicTypeSize in [.large, PhoneTheme.largestTextSize] {
        var opened: [PhoneRootSheet] = []
        let button = PhoneDrawerStageButton(action: action, row: row, machine: "Office") {
            if let sheet = row.shipSheet(on: host) { opened.append(sheet) }
        }
        let (window, view) = PhoneSnapshot.laidOutView(of: button.frame(width: 220), dynamicTypeSize: size)
        defer { window.orderOut(nil) }
        let node = try #require(a3012Nodes(view).first { $0.id == "drawer.stageAction.office/ws-images" })
        #expect(opened.isEmpty)
        #expect(node.press())
        #expect(opened == [.ship(.init(recordID: "office", workspaceID: "ws-images"))])
    }
}
