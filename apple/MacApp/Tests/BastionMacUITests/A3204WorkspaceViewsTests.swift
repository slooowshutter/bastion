import AppKit
import BastionKit
import SwiftUI
import Testing

@testable import BastionMacUI

@MainActor @Test func a3204_visibleWorkRetainsItsProjectMachineAndStatus() throws {
    let bench = try A2207Bench(A959States())
    let hosts = bench.hosts.hosts
    let rows = HomeOverviewData.workspaces(hosts: hosts, agents: bench.model.state.all, ports: { _, _ in [] })
    #expect(Set(rows.map(\.workspaceID)) == ["w-alpha", "w-beta", "w-move", "w-gamma", "w-fail"])
    #expect(Set(rows.filter { $0.statusGroup == .inReview }.map(\.workspaceID)) == ["w-alpha", "w-beta"])
    let alpha = try #require(rows.first { $0.workspaceID == "w-alpha" })
    let original = try #require(hosts.first?.work.workspaces.first { $0.workspaceID == "w-alpha" })
    #expect(alpha.branch == original.branch)
    #expect(alpha.hostID == hosts.first?.chip.id)
    var copy = original
    copy.branch = "admin/second"
    bench.hosts.hosts[1].work.workspaces.append(copy)
    bench.hosts.hosts[1].work.projects = hosts[0].work.projects
    bench.hosts.hosts[1].work.progress[copy.workspaceID] = .with {
        $0.workspaceID = copy.workspaceID
        $0.stage = .merged
        $0.left = [.with { $0.id = "pr_open"; $0.url = "https://github.com/example/app/pull/42" }]
    }
    let peers = HomeOverviewData.workspaces(hosts: bench.hosts.hosts, agents: [], ports: { _, _ in [] })
    let second = try #require(peers.first { $0.branch == copy.branch })
    #expect(alpha.id != second.id)
    #expect(second.statusGroup == .done && second.pullLabel == "PR #42")
    bench.hosts.hosts = hosts
    second.open(on: bench.model, with: bench.work)
    #expect(bench.spy.workspaces.isEmpty)
    let setup = try #require(rows.first { $0.workspaceID == "w-fail" })
    setup.open(on: bench.model, with: bench.work)
    #expect(bench.spy.workspaces == [setup.workspaceID])
}

@MainActor @Test func a3204_homeBoardAndTableAtTwoWidths() throws {
    let bench = try A2207Bench(A959States())
    bench.model.isFixture = true
    let tokens = bench.model.look.tokens
    bench.hosts.hosts[0].work.progress["w-alpha"]?.linesAdded = 4_103
    bench.hosts.hosts[0].work.progress["w-alpha"]?.linesRemoved = 35
    for mode in [HomeWorkspaceMode.board, .table] {
        for width: CGFloat in [420, 1080] {
            let page = HomeWorkspaceViews(model: bench.model, work: bench.work, presentation: mode, width: width)
                .notionTokens(tokens)
                .frame(width: width, height: 560, alignment: .topLeading)
                .background(Color(tokens.work.color()))
            let view = NSHostingView(rootView: page)
            let png = try Snapshotter.png(of: view, size: NSSize(width: width, height: 560), scale: 1)
            #expect(inkShare(of: png, background: tokens.work.color()) > 0.005)
            if let folder = ProcessInfo.processInfo.environment["A3204_SHOTS"] {
                try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(mode.rawValue)-\(Int(width)).png"))
            }
        }
    }
}
