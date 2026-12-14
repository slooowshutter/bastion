import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor private func a4103Host(_ setup: A710Setup) throws -> PhoneHost {
    var host = try #require(setup.model.hosts.first)
    host.record.deviceID = "phone"
    host.work.chats = []
    host.work.organizations = [.with { $0.organizationID = "org"; $0.gitLoginID = "login" }]
    host.work.projects[0].kind = .git
    host.work.projects[0].organizationID = "org"
    host.work.projects[0].originURL = "git@github.com:team/board.git"
    host.work.workspaces[0].branch = "photos"
    let url = "https://github.com/team/board/pull/42"
    var progress = BNWorkspaceProgress()
    progress.workspaceID = host.work.workspaces[0].workspaceID
    progress.stage = .inReview
    progress.linesAdded = 19
    progress.linesRemoved = 7
    progress.left = [
        .with { $0.id = "agent_done"; $0.state = .done },
        .with { $0.id = "committed"; $0.state = .done },
        .with { $0.id = "questions"; $0.state = .done },
        .with { $0.id = "pr_open"; $0.state = .done; $0.url = url },
        .with { $0.id = "ci"; $0.state = .notDone; $0.who = .github; $0.url = url + "/checks" },
        .with { $0.id = "merge"; $0.state = .notDone; $0.url = url }
    ]
    host.work.progress[progress.workspaceID] = progress
    return host
}

@MainActor private func a4103Row(_ host: PhoneHost) throws -> PhoneDrawerRow {
    try #require(PhoneRoot.drawerRows(hosts: [host], facts: [:], now: Date()).first)
}

@MainActor @Test func a4103_pendingAndMeasuredChangesRequireTheCurrentReview() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true)
    defer { Task { await setup.end() } }
    let connection = try #require(setup.model.connection(ofRecord: setup.record.id))
    let host = try a4103Host(setup)
    let row = try a4103Row(host)
    let id = row.workspace.id
    let source = PhoneDrawerGroups(host, machine: host.record.name, connection: connection)
    let review = try #require(PhoneHomeReview(row, in: [source]))
    let values = PhoneHomeValues.of(rows: [row], needsYou: 0, machines: [])
    #expect(review.number == 42 && review.checksPending)
    #expect(values.shippingChanges(row, review: review) == "+19 −7")
    #expect(values.ship.isEmpty && values.needsYou == 0)
    #expect(PhoneHomeReview(row, in: [source, source]) == nil)
    #expect(PhoneHomeReview(row, in: []) == nil)
    #expect(values.shippingChanges(row, review: nil) == nil)

    let ci = try #require(host.work.progress[id]?.left[4])
    let edits: [(inout PhoneHost) -> Void] = [
        { $0.work.progress[id]?.left[4].state = .done },
        { $0.work.progress[id]?.left[4].who = .agent },
        { $0.work.progress[id]?.left[4].url = "https://github.com/team/board/pull/43" },
        { $0.work.progress[id]?.left.append(ci) },
        { $0.work.progress[id]?.left.remove(at: 4) }
    ]
    for edit in edits {
        var changed = host
        edit(&changed)
        let updated = try a4103Row(changed)
        let current = try #require(PhoneHomeReview(updated, in: [source]))
        #expect(!current.checksPending)
        #expect(values.shippingChanges(updated, review: current) == "+19 −7")
        #expect(review.sheet(on: changed) == nil)
    }
    var changed = host
    changed.host.epoch = (host.host.epoch ?? 0) &+ 1
    let stale = try a4103Row(changed)
    #expect(PhoneHomeReview(stale, in: [source]) == nil)
    changed = host
    changed.work.progress[id]?.clearLinesAdded()
    let partial = try a4103Row(changed)
    #expect(values.shippingChanges(partial, review: review) == nil)
    #expect(values.shippingChanges(partial, review: PhoneHomeReview(partial, in: [source])) == "−7")
    changed.work.progress[id]?.clearLinesRemoved()
    let missing = try a4103Row(changed)
    #expect(values.shippingChanges(missing, review: PhoneHomeReview(missing, in: [source])) == nil)
}

@MainActor @Test func a4103_readyCountsMatchTheLiveShippingTarget() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true)
    defer { Task { await setup.end() } }
    let connection = try #require(setup.model.connection(ofRecord: setup.record.id))
    var host = try a4103Host(setup)
    let id = host.work.workspaces[0].workspaceID
    host.work.progress[id]?.stage = .readyToMerge
    host.work.progress[id]?.left[4].state = .done
    host.work.progress[id]?.linesRemoved = 0
    let row = try a4103Row(host)
    let link = try #require(PhoneMachineLink(host.id, hosts: [host], connection: connection, generation: 0))
    let target = try #require(NeedsYouShipping(row, on: link))
    let machine = PhoneMachineRow(recordID: host.id, machine: .home, address: "", link: .connected)
    var values = PhoneHomeValues.of(rows: [row], needsYou: 0, machines: [machine])
    #expect(values.shippingChanges(row, review: nil) == nil)
    values.shippingTargets = [target.id: target]
    #expect(values.shippingChanges(row, review: nil) == "+19 −0")
    host.work.progress[id]?.linesAdded = 23
    let updated = try a4103Row(host)
    #expect(values.shippingChanges(updated, review: nil) == nil)
    values.machines[0].link = .connecting
    #expect(values.shippingChanges(row, review: nil) == nil)
}

#if os(macOS)
import AppKit

@MainActor @Test func a4103_compactHomeSpeaksTheStatusAndViewOnlyOpensShip() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true)
    defer { Task { await setup.end() } }
    let connection = try #require(setup.model.connection(ofRecord: setup.record.id))
    let host = try a4103Host(setup)
    let row = try a4103Row(host)
    let source = PhoneDrawerGroups(host, machine: host.record.name, connection: connection)
    let values = PhoneHomeValues.of(rows: [row], needsYou: 0, machines: [])
    for size in [DynamicTypeSize.large, PhoneTheme.largestTextSize] {
        var opened: [String] = []
        var sheets: [PhoneRootSheet] = []
        var ships = 0
        let actions = PhoneHomeActions(
            open: { opened.append($0.id) }, ship: { _ in ships += 1 }, reviewSources: [source],
            viewReview: { review in
                if let sheet = review.sheet(on: host) { sheets.append(sheet) }
            })
        let screen = PhoneHomeScreen(values: values, actions: actions).frame(width: 284)
        let (window, root) = PhoneSnapshot.laidOutView(of: screen, dynamicTypeSize: size)
        defer { window.orderOut(nil) }
        let nodes = a3012Nodes(root)
        let primary = try #require(nodes.first { $0.id == "home.row." + row.id })
        let words = primary.object.accessibilityLabel?() ?? ""
        #expect(words.contains("Checks pending") && words.contains("PR #42") && words.contains("+19 −7"))
        let view = try #require(nodes.first { $0.id == "home.review." + row.id })
        #expect(view.object.accessibilityLabel?()?.contains("View review, pull request 42") == true)
        #expect(!nodes.contains { $0.id == "home.ship." + row.id })
        #expect(sheets.isEmpty && opened.isEmpty && ships == 0)
        #expect(view.press())
        #expect(sheets == [.ship(.init(recordID: host.id, workspaceID: row.workspace.id))])
        #expect(primary.press())
        #expect(opened == [row.id] && ships == 0)
    }
}
#endif
