import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor private func visible65(_ bench: A2207Bench, filter: HomeWorkspaceFilter) -> HomeWorkspaceLayout {
    let hosts = bench.hosts.hosts
    let rows = HomeOverviewData.workspaces(hosts: hosts, agents: [], ports: { _, _ in [] })
    return HomeWorkspaceLayout(hosts: hosts, workspaces: rows, filter: filter,
                               nowMs: bench.model.nowMs, timeZone: bench.model.timeZone)
}

@MainActor @Test func a3665_filteringAndGroupingNeverCombineProjectsOrMachinesWithTheSameName() throws {
    let bench = try A2207Bench(A959States())
    let source = bench.hosts.hosts[0]
    var second = try #require(source.work.workspaces.first { $0.workspaceID == "w-alpha" })
    second.branch = "parallel"
    bench.hosts.hosts[1].work.projects = source.work.projects
    bench.hosts.hosts[1].work.workspaces = [second]
    var filter = HomeWorkspaceFilter(group: .project)
    let all = visible65(bench, filter: filter)
    let peers = all.rows.filter { $0.workspaceID == "w-alpha" }
    try #require(peers.count == 2)
    #expect(peers[0].projectKey != peers[1].projectKey)
    let other = try #require(peers.first { $0.branch == "parallel" })
    filter.project = other.projectKey
    filter.query = "pArALLeL"
    let one = visible65(bench, filter: filter)
    #expect(one.rows == [other])
    #expect(one.columns.map(\.id) == [.project(other.projectKey)])
    filter.machine = source.chip.id
    #expect(visible65(bench, filter: filter).rows.isEmpty)
    filter.machine = nil
    bench.hosts.hosts.remove(at: 1)
    #expect(visible65(bench, filter: filter).rows.isEmpty)
    filter.clear()
    #expect(filter == HomeWorkspaceFilter(group: .project))
    #expect(!visible65(bench, filter: filter).rows.isEmpty)
    bench.hosts.hosts.append(source)
    #expect(visible65(bench, filter: filter).rows.allSatisfy { $0.hostID != source.chip.id })
}

@MainActor @Test func a3665_datesUseLocalCreationFromMondayAcrossTheClockChange() throws {
    let zone = try #require(TimeZone(identifier: "Europe/Paris"))
    let fmt = ISO8601DateFormatter()
    func instant(_ value: String) throws -> UInt64 {
        let date = try #require(fmt.date(from: value))
        return UInt64(date.timeIntervalSince1970 * 1000)
    }
    let now = try instant("2026-03-30T00:01:00Z")
    var filter = HomeWorkspaceFilter(stage: .inReview, when: .lastWeek)
    let bench = try A2207Bench(A959States())
    let layout = visible65(bench, filter: HomeWorkspaceFilter())
    var row = try #require(layout.rows.first { $0.workspaceID == "w-alpha" })
    row.createdMs = try instant("2026-03-29T21:59:59Z")
    #expect(filter.apply([row], nowMs: now, timeZone: zone) == [row])
    row.createdMs = try instant("2026-03-29T22:00:00Z")
    #expect(filter.apply([row], nowMs: now, timeZone: zone).isEmpty)
    for when in [HomeWorkspaceFilter.When.today, .week, .month] {
        filter.when = when
        #expect(filter.apply([row], nowMs: now, timeZone: zone) == [row])
    }
    row.createdMs = nil
    #expect(filter.apply([row], nowMs: now, timeZone: zone).isEmpty)
    row.createdMs = UInt64.max
    #expect(filter.apply([row], nowMs: now, timeZone: zone).isEmpty)
    filter.when = nil
    filter.stage = .done
    #expect(filter.apply([row], nowMs: now, timeZone: zone).isEmpty)
}

@MainActor @Test func a3665_listAndGalleryInNarrowAndWideHome() throws {
    let bench = try A2207Bench(A959States())
    bench.model.isFixture = true
    let tokens = bench.model.look.tokens
    for mode in [HomeWorkspaceMode.gallery, .list, .board, .table] {
        for width: CGFloat in [360, 1160] {
            let page = HomeWorkspaceViews(model: bench.model, work: bench.work, presentation: mode, width: width)
                .notionTokens(tokens)
                .frame(width: width, height: 640, alignment: .topLeading)
                .background(Color(tokens.work.color()))
            let view = NSHostingView(rootView: page)
            let png = try Snapshotter.png(of: view, size: NSSize(width: width, height: 640), scale: 1)
            #expect(inkShare(of: png, background: tokens.work.color()) > 0.005)
            Attachment.record(png, named: "a3665-\(mode.rawValue)-\(Int(width)).png")
        }
    }
}

@MainActor @Test func a3665_openingTheSelectedWorkspaceRequiresItToStillExist() async throws {
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let app: NSObject = NSApplication.shared
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: true), with: key)
    defer { _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: before), with: key) }

    let bench = try A2207Bench(A959States())
    let rows = visible65(bench, filter: HomeWorkspaceFilter()).rows
    let selected = try #require(rows.first { $0.workspaceID == "w-alpha" })
    let view = HomeWorkspaceViews(model: bench.model, work: bench.work, presentation: .list, width: 850)
        .notionTokens(bench.model.look.tokens)
    let root = NSHostingView(rootView: view)
    let window = host(root, size: NSSize(width: 850, height: 680))
    defer { window.close() }

    @MainActor func elements65() -> [String: AnyObject] {
        var elements: [String: AnyObject] = [:]
        var pending: [AnyObject] = [root]
        var seen = Set<ObjectIdentifier>()
        while let node = pending.popLast() {
            if !seen.insert(ObjectIdentifier(node)).inserted { continue }
            if let id = node.accessibilityIdentifier?() { elements[id] = node }
            pending += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return elements
    }
    @MainActor func find65(_ id: String) -> AnyObject? { elements65()[id] }
    let id = "home.list." + selected.id
    try await a35Until("accessible workspace actions") { !elements65().isEmpty }
    let live = elements65()
    try #require(live[id] != nil && live["home.filter.search"] != nil, "Available controls \(live.keys.sorted())")
    // NeedsYouWork opens the lead chat for an active workspace or the workspace itself otherwise.
    let spy = bench.spy
    bench.model.openChat = { lead in
        #expect(lead.hostID == selected.hostID)
        spy.workspaces.append(lead.workspaceID)
    }
    let old = try #require(find65(id))
    let source = bench.hosts.hosts
    bench.hosts.hosts.removeFirst()
    _ = old.accessibilityPerformPress?()
    bench.model.objectWillChange.send()
    try await a35Until("the original workspace disappeared") { find65(id) == nil }
    #expect(bench.spy.workspaces.isEmpty)
    bench.hosts.hosts = source
    bench.model.objectWillChange.send()
    try await a35Until("the live workspace") { find65(id) != nil }
    try #require(find65(id)?.accessibilityPerformPress?() == true)
    try await a35Until("the workspace opened") { !spy.workspaces.isEmpty }
    #expect(bench.spy.workspaces == [selected.workspaceID])
}
