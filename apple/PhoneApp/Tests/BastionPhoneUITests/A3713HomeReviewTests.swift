import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor private func a3713Mac(_ setup: A710Setup, _ record: String) throws -> PhoneHost {
    var mac = try #require(setup.model.hosts.first)
    mac.record.id = record
    mac.record.firstHostID = "paired-\(record)"
    mac.record.name = record == "home" ? "Home Mac" : "Office Mac"
    mac.work.chats = []
    mac.work.organizations = [.with { $0.organizationID = "org"; $0.gitLoginID = "login" }]
    mac.work.projects[0].kind = .git
    mac.work.projects[0].organizationID = "org"
    mac.work.projects[0].originURL = "git@github.com:team/board.git"
    mac.work.workspaces[0].branch = "topic"
    mac.work.workspaces[0].name = "Settings"
    var progress = BNWorkspaceProgress()
    progress.workspaceID = mac.work.workspaces[0].workspaceID
    progress.stage = .inReview
    progress.left = [
        .with { $0.id = "pr_open"; $0.state = .done; $0.url = "https://github.com/team/board/pull/42" },
        .with { $0.id = "merge"; $0.state = .notDone }
    ]
    mac.work.progress[progress.workspaceID] = progress
    return mac
}

@MainActor @Test func a3713_onlyTheSameOpenReviewCanShowItsSheet() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true)
    defer { Task { await setup.end() } }
    let connection = try #require(setup.model.connection(ofRecord: setup.record.id))
    let mac = try a3713Mac(setup, "home")
    let source = PhoneDrawerGroups(mac, machine: mac.record.name, connection: connection)
    func review(_ host: PhoneHost) -> PhoneHomeReview? {
        guard let row = PhoneRoot.drawerRows(hosts: [host], facts: [:], now: Date()).first else { return nil }
        return PhoneHomeReview(row, in: [source])
    }
    let action = try #require(review(mac))
    let id = action.row.workspace.id
    #expect(action.number == 42 && action.available)
    #expect(action.sheet(on: mac) == .ship(.init(recordID: mac.id, workspaceID: id)))
    #expect(PhoneHomeReview(action.row, in: [source, source]) == nil)
    #expect(PhoneHomeReview(action.row, in: [PhoneDrawerGroups(mac, machine: mac.record.name, connection: nil)]) == nil)
    let changes: [(inout PhoneHost) -> Void] = [
        { $0.state = .disconnected }, { $0.catchingUp = true }, { $0.record.firstHostID = "replacement" },
        { $0.host.epoch = nil }, { $0.work.progress[id]?.stage = .readyForPr },
        { $0.work.progress[id]?.stage = .readyToMerge }, { $0.work.progress[id]?.stage = .merged },
        { $0.work.progress[id]?.left[0].url = "https://github.com/team/other/pull/42" },
        { $0.work.progress[id]?.left[1].url = "https://github.com/team/board/pull/77" },
        { $0.work.progress[id]?.left[0].url = "" }, { $0.work.projects[0].originURL = "https://github.com/other/board" }
    ]
    for change in changes {
        var changed = mac
        change(&changed)
        #expect(review(changed) == nil)
        #expect(action.sheet(on: changed) == nil)
    }
    var busy = mac
    busy.work.chats = [.with { $0.chatID = "chat"; $0.workspaceID = id; $0.state = .requiresAction; $0.pendingApprovals = 1 }]
    #expect(review(busy)?.available == false)
    #expect(action.sheet(on: busy) == nil)
}

#if os(macOS)
import AppKit

@MainActor @Test func a3713_twoMacsWithTheSameWorkspaceKeepSeparateActions() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true)
    defer { Task { await setup.end() } }
    let connection = try #require(setup.model.connection(ofRecord: setup.record.id))
    let home = try a3713Mac(setup, "home")
    let office = try a3713Mac(setup, "office")
    let hosts = [home, office]
    let rows = PhoneRoot.drawerRows(hosts: hosts, facts: [:], now: Date())
    let sources = hosts.map { PhoneDrawerGroups($0, machine: $0.record.name, connection: connection) }
    let values = PhoneHomeValues.of(rows: rows, needsYou: 0, machines: [])
    #expect(values.shipping.count == 2 && values.ship.isEmpty)
    #expect(!values.summary.contains("ready to ship"))
    let row = try #require(rows.first { $0.recordID == office.id })
    for size in [DynamicTypeSize.large, PhoneTheme.largestTextSize] {
        var opened: [String] = []
        var sheets: [PhoneRootSheet] = []
        var ships = 0
        let actions = PhoneHomeActions(
            open: { opened.append($0.id) }, ship: { _ in ships += 1 }, reviewSources: sources,
            viewReview: { action in
                if let sheet = action.sheet(on: office) { sheets.append(sheet) }
            })
        let screen = PhoneHomeScreen(values: values, actions: actions).frame(width: 320)
        let (window, root) = PhoneSnapshot.laidOutView(of: screen, dynamicTypeSize: size)
        defer { window.orderOut(nil) }
        let nodes = a3012Nodes(root)
        let view = try #require(nodes.first { $0.id == "home.review." + row.id })
        #expect(view.object.accessibilityLabel?()?.contains("pull request 42") == true)
        #expect(view.object.accessibilityLabel?()?.contains("Office Mac") == true)
        #expect(!nodes.contains { $0.id == "home.ship." + row.id })
        #expect(sheets.isEmpty && opened.isEmpty && ships == 0)
        #expect(view.press())
        #expect(sheets == [.ship(.init(recordID: office.id, workspaceID: row.workspace.id))])
        let primary = try #require(nodes.first { $0.id == "home.row." + row.id })
        #expect(primary.press())
        #expect(opened == [row.id] && ships == 0)
    }
}
#endif
