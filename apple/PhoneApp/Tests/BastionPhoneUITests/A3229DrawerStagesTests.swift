import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@MainActor private func a3229Host(_ id: String) -> PhoneDrawerGroups {
    var host = NeedsYouChiefSample.host
    host.record.id = id
    return PhoneDrawerGroups(host, machine: id, connection: nil)
}

@MainActor @Test func a3229_stagesKeepOneCopyInOrderAcrossPairedRecords() {
    func row(_ id: String, _ stage: BNWorkspaceStage?, _ state: PhoneAgentState = .idle, on record: String = "home") -> PhoneDrawerRow {
        var workspace = PhoneSample.chatWorkspace
        workspace.id = id
        workspace.state = state
        return PhoneDrawerRow(recordID: record, workspace: workspace, projectID: "project", stage: stage, chats: [])
    }
    let waiting = row("waiting", .readyToMerge, .needsYou)
    let pinned = row("shared", .inReview)
    let other = row("shared", .readyToMerge, on: "office")
    let rows = [
        row("closed", .closed), row("new", .UNRECOGNIZED(100)), waiting, row("failed", .building, .failed),
        row("idea", .idea), row("unspecified", .unspecified), row("missing", nil), row("pr", .readyForPr),
        row("review", .inReview), row("working", .building, .working), pinned, row("merged", .merged), other,
    ]
    var values = PhoneDrawerValues(rows: rows, pinned: [waiting.id, pinned.id], groupHosts: [a3229Host("home"), a3229Host("office")])
    let sections = values.stages(rows + [other])
    #expect(sections.map(\.title) == [
        "Needs you", "Pinned", "Building", "Ready for PR", "In review", "Ready to merge", "Merged", "Idea", "Closed", "Stage not reported",
    ])
    #expect(sections.map { $0.rows.count } == [2, 1, 1, 1, 1, 1, 1, 1, 1, 3])
    #expect(sections.flatMap(\.rows).count == rows.count)
    #expect(Set(sections.flatMap(\.rows).map(\.id)) == Set(rows.map(\.id)))
    #expect(values.stages([pinned, other]).map(\.rows) == [[pinned], [other]])
    values.pinned.remove(pinned.id)
    #expect(values.stages([pinned]).first?.id == .stage(.inReview))
    #expect(values.stages([]).isEmpty)
}

@MainActor @Test func a3229_hostProgressIdentityAndFreshnessMoveTheSameRow() throws {
    var host = NeedsYouChiefSample.host
    host.work.chief = ChiefState()
    let workspace = try #require(host.work.workspaces.first)
    host.work.workspaces = [workspace]
    var progress = BNWorkspaceProgress()
    progress.stage = .readyToMerge
    progress.workspaceID = "elsewhere"
    let id = workspace.workspaceID
    func sections() -> [PhoneDrawerStageSection] {
        let rows = PhoneRoot.drawerRows(hosts: [host], facts: [:], now: Date())
        return PhoneDrawerValues(groupHosts: [PhoneDrawerGroups(host, machine: "Home", connection: nil)]).stages(rows)
    }
    host.work.progress[id] = progress
    #expect(sections().first?.id == .unknown)
    host.work.progress[id]?.workspaceID = id
    let before = try #require(sections().first)
    #expect(before.id == .stage(.readyToMerge))
    host.work.progress[id]?.stage = .merged
    #expect(sections().first?.id == .stage(.merged))
    #expect(sections().first?.rows.first?.id == before.rows.first?.id)
    host.catchingUp = true
    #expect(sections().first?.id == .stale)
    host.catchingUp = false
    host.state = .disconnected
    #expect(sections().first?.id == .stale)
    host.state = .ready
    #expect(sections().first?.id == .stage(.merged))
    host.work.workspaces[0].state = .archived
    #expect(sections().isEmpty)
    host.work.workspaces[0].state = .restoring
    #expect(sections().isEmpty)
}

@MainActor @Test func a3229_mergedControlWorksAtBothSizes() throws {
    let section = PhoneDrawerStageSection(id: .stage(.merged), rows: [try #require(PhoneDrawerSample.rows.first)])
    for size: DynamicTypeSize in [.large, PhoneTheme.largestTextSize] {
        var expanded = false
        let header = PhoneDrawerStageHeader(section: section, expanded: Binding(get: { expanded }, set: { expanded = $0 }))
        let drawer = VStack {
            PhoneDrawerGroupingPicker(grouping: .constant(.stages), hasGroups: true)
            header
        }.frame(width: PhoneTheme.Drawer.width)
        let (window, view) = PhoneSnapshot.laidOutView(of: drawer, dynamicTypeSize: size)
        defer { window.orderOut(nil) }
        let nodes = a3012Nodes(view)
        #expect(nodes.contains { $0.id == "drawer.grouping" })
        let toggle = try #require(nodes.first { $0.id == "drawer.stage.Merged" })
        #expect(toggle.press())
        #expect(expanded)
        #expect(toggle.press())
        #expect(!expanded)
    }
}
