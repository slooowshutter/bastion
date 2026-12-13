import AppKit
import BastionKit
import SwiftUI
import Testing

@testable import BastionMacUI

@MainActor private func projectBench() throws -> A2207Bench {
    let bench = try A2207Bench(A959States())
    bench.model.isFixture = true
    bench.hosts.hosts[0].work.organizations = [.with { $0.organizationID = "org"; $0.name = "Studio" }]
    bench.hosts.hosts[0].work.projects[0].organizationID = "org"
    bench.hosts.hosts[0].work.projects[0].originURL = "https://example.com/hidden"
    bench.hosts.hosts[0].work.projects.append(.with {
        $0.projectID = "notes"; $0.name = "Notes"; $0.kind = .folder
        $0.folderName = "/private/hidden"
    })
    bench.hosts.hosts[0].work.projects.append(.with { $0.projectID = "chief"; $0.name = "Chief"; $0.chief = true })
    return bench
}

@MainActor @Test func a3218_projectsKeepListedFoldersButOnlyShowTheirOwnWorkspaces() throws {
    let bench = try projectBench()
    var hosts = bench.hosts.hosts
    let first = try #require(hosts.first)
    hosts[1].work.projects = [first.work.projects[0]]
    hosts[1].chip.name = first.chip.name
    hosts[1].work.workspaces = [a959Workspace("w-alpha", "Remote")]
    let rows = HomeOverviewData.workspaces(hosts: hosts, agents: [], ports: { _, _ in [] })
    let machines = [NeedsYouMachine(id: hosts[1].chip.id, name: "Away", needsUpdate: false, reason: "Not connected")]
    let result = HomeProjectSummary.make(hosts: hosts, machines: machines, rows: rows + rows)
    #expect(result.count == 3)
    let home = try #require(result.first)
    #expect(home.organization == "Studio" && home.kind == "Git repository" && !home.unavailable)
    #expect(Set(home.rows.map(\.workspaceID)) == ["w-alpha", "w-beta", "w-move", "w-fail"])
    #expect(home.rows.count == 4)
    let folder = try #require(result.first { $0.kind == "Folder" })
    #expect(folder.rows.isEmpty)
    let away = try #require(result.last)
    #expect(away.id != home.id && away.project.title != home.project.title)
    #expect(away.unavailable && away.rows.map(\.name) == ["Remote"])
    #expect(!String(reflecting: result).contains("hidden"))
    #expect(HomeProjectSummary.make(hosts: [], machines: [], rows: rows).isEmpty)
}

@MainActor @Test func a3218_openRequiresTheSameProjectOnAnAvailableMac() throws {
    let bench = try projectBench()
    let hosts = bench.hosts.hosts
    let rows = HomeOverviewData.workspaces(hosts: hosts, agents: [], ports: { _, _ in [] })
    let row = try #require(rows.first { $0.workspaceID == "w-alpha" })
    var chats: [DashboardAgent] = []
    bench.model.openChat = { chats.append($0) }
    var source = bench.work.source
    source.machines = { [NeedsYouMachine(id: row.hostID, name: "Away", needsUpdate: true, reason: "")] }
    let offline = NeedsYouWork(model: bench.model, source: source)
    row.open(on: bench.model, with: offline, fromProject: true)
    #expect(bench.spy.workspaces.isEmpty)
    bench.hosts.hosts[0].work.projects = []
    row.open(on: bench.model, with: bench.work, fromProject: true)
    #expect(bench.spy.workspaces.isEmpty)
    bench.hosts.hosts = hosts
    bench.hosts.hosts[0].work.workspaces[0].projectID = "notes"
    row.open(on: bench.model, with: bench.work, fromProject: true)
    #expect(bench.spy.workspaces.isEmpty)
    bench.hosts.hosts = hosts
    #expect(chats.isEmpty)
    row.open(on: bench.model, with: bench.work, fromProject: true)
    #expect(chats.map(\.workspaceID) == [row.workspaceID])
    #expect(chats.map(\.hostID) == [row.hostID])
    let setup = try #require(rows.first { $0.workspaceID == "w-fail" })
    setup.open(on: bench.model, with: bench.work, fromProject: true)
    #expect(bench.spy.workspaces == [setup.workspaceID])
}

@MainActor @Test func a3218_projectChipsAndSidebarDrawAtBothWidths() throws {
    let bench = try projectBench()
    let tokens = bench.model.look.tokens
    for width: CGFloat in [420, 1080] {
        let page = HomeWorkspaceViews(model: bench.model, work: bench.work, presentation: .projects, width: width)
            .notionTokens(tokens)
            .frame(width: width, height: 560, alignment: .topLeading)
            .background(Color(tokens.work.color()))
        let view = NSHostingView(rootView: page)
        let png = try Snapshotter.png(of: view, size: NSSize(width: width, height: 560), scale: 1)
        #expect(inkShare(of: png, background: tokens.work.color()) > 0.005)
        if let folder = ProcessInfo.processInfo.environment["A3218_SHOTS"] {
            try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("projects-\(Int(width)).png"))
        }
    }
}
