import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor private func a4426Bench() throws -> A2207Bench {
    let bench = try A2207Bench(A959States())
    let now = try Date("2026-03-29T22:10:00Z", strategy: .iso8601)
    let made = try Date("2026-03-28T23:20:00Z", strategy: .iso8601)
    bench.model.isFixture = true
    bench.model.timeZone = try #require(TimeZone(identifier: "Europe/Paris"))
    bench.model.clock = { now }
    bench.model.refresh()

    let org = BastionID.make(), project = BastionID.make(), id = BastionID.make()
    var state = WorkState()
    state.organizations = [.with { $0.organizationID = org; $0.name = "Studio" }]
    state.projects = [.with {
        $0.projectID = project; $0.organizationID = org; $0.name = "Alpine"
        $0.kind = .git; $0.createdMs = 1; $0.originURL = "https://github.com/studio/alpine.git"
    }]
    var space = a959Workspace(id, "Summit")
    space.projectID = project
    space.createdMs = UInt64(made.timeIntervalSince1970 * 1000)
    state.workspaces = [space]
    var progress = a1712Progress(id, .inReview, .you, next: "Review", updated: bench.model.nowMs)
    progress.left = ["agent_done", "committed", "questions", "pr_open", "merge"].map { step in
        .with {
            $0.id = step
            $0.state = step == "merge" ? .notDone : .done
            if step == "pr_open" || step == "merge" { $0.url = "https://github.com/studio/alpine/pull/42" }
        }
    }
    state.progress[id] = progress
    let host = try #require(bench.hosts.hosts.first)
    bench.hosts.hosts = [WorkHost(chip: host.chip, work: state)]
    return bench
}

@MainActor @Test func a4426_reviewNeedsOneCurrentProjectAndMatchingSteps() throws {
    let bench = try a4426Bench()
    let host = try #require(bench.hosts.hosts.first)
    let space = try #require(host.work.workspaces.first)
    let id = space.workspaceID
    let original = try #require(host.work.progress[id])
    func facts(_ change: (inout WorkState) -> Void) -> HomeWorkspaceTableFacts? {
        var current = host
        change(&current.work)
        let rows = HomeOverviewData.workspaces(hosts: [current], agents: [], ports: { _, _ in [] })
        return HomeWorkspaceTableFacts.read(rows, hosts: [current], model: bench.model, work: bench.work).values.first
    }
    let current = try #require(facts { _ in })
    #expect(current.review == "PR #42")
    // The clocks advanced in Paris. Yesterday began less than 24 hours ago.
    #expect(current.created == "Yesterday")
    #expect(current.edited == "22 h")
    #expect(facts { $0.progress[id]?.stage = .readyToMerge }?.review == "PR #42")
    #expect(facts { $0.progress = [:] }?.created == "Yesterday")
    #expect(facts { $0.progress = [:] }?.review == nil)
    #expect(facts { $0.progress[id]?.left.append(original.left[3]) }?.review == nil)
    #expect(facts { $0.progress[id]?.left[4].url = "https://github.com/studio/alpine/pull/43" }?.review == nil)
    #expect(facts { $0.projects[0].originURL = "https://github.com/studio/other.git" }?.review == nil)
    #expect(facts { $0.projects[0].createdMs = space.createdMs + 1 }?.review == nil)
    #expect(facts { $0.progress[id]?.workspaceID = BastionID.make() }?.review == nil)
    #expect(facts { $0.progress[id]?.updatedMs = space.createdMs - 1 }?.review == nil)
    #expect(facts { $0.progress[id]?.updatedMs = bench.model.nowMs + 1 }?.review == nil)
    #expect(facts {
        $0.progress[id]?.stage = .merged
        $0.progress[id]?.left[4].state = .done
    }?.review == nil)
    #expect(facts { $0.workspaces[0].createdMs = 0 }?.created == nil)
    #expect(facts { $0.workspaces[0].createdMs = bench.model.nowMs + 1 }?.created == nil)
    #expect(facts { $0.workspaces[0].createdMs = bench.model.nowMs + 1 }?.edited == nil)
}

@MainActor @Test func a4426_staleAmbiguousAndUnavailableHostsWithholdEvidence() throws {
    let bench = try a4426Bench()
    let host = try #require(bench.hosts.hosts.first)
    let rows = HomeOverviewData.workspaces(hosts: [host], agents: [], ports: { _, _ in [] })
    let row = try #require(rows.first)
    func facts(_ hosts: [WorkHost], _ work: NeedsYouWork) -> HomeWorkspaceTableFacts? {
        HomeWorkspaceTableFacts.read(rows, hosts: hosts, model: bench.model, work: work)[row.id]
    }
    #expect(facts([host, host], bench.work) == nil)
    var replaced = host
    replaced.work.workspaces[0].createdMs += 1
    #expect(facts([replaced], bench.work) == nil)
    replaced = host
    replaced.work.workspaces[0].projectID = BastionID.make()
    #expect(facts([replaced], bench.work) == nil)
    replaced = host
    replaced.work.workspaces[0].branch = "other"
    #expect(facts([replaced], bench.work) == nil)
    var source = bench.work.source
    source.machines = { [.init(id: row.hostID, name: row.hostName, needsUpdate: true, reason: "Update")] }
    #expect(facts([host], NeedsYouWork(model: nil, source: source)) == nil)
    bench.model.isFixture = false
    bench.model.registeredApp = { nil }
    #expect(facts([host], bench.work) == nil)
}

@MainActor @Test func a4426_tableAnnouncesBothColumnsAndOpensAtEitherWidth() async throws {
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let prior = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = app.perform(set, with: NSNumber(value: prior), with: key) }

    for width: CGFloat in [360, 1320] {
        let bench = try a4426Bench()
        let hosts = bench.hosts.hosts
        let target = try #require(HomeOverviewData.workspaces(hosts: hosts, agents: [], ports: { _, _ in [] }).first)
        let page = HomeWorkspaceViews(model: bench.model, work: bench.work, presentation: .table, width: width)
            .notionTokens(bench.model.look.tokens)
        let root = NSHostingView(rootView: page)
        let window = host(root, size: NSSize(width: width, height: 600))
        defer { window.close() }
        func button() -> AnyObject? {
            root.layoutSubtreeIfNeeded()
            var nodes: [AnyObject] = [root]
            var seen = Set<ObjectIdentifier>()
            while let node = nodes.popLast() {
                guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
                if node.accessibilityIdentifier?() == "home.table." + target.id { return node }
                nodes += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
            }
            return nil
        }
        try await a923Until("workspace in the table") { button() != nil }
        let row = try #require(button())
        let label = try #require(row.accessibilityLabel?())
        #expect(label.contains("Review PR #42"))
        #expect(label.contains("Created Yesterday"))
        #expect(label.contains("Edited 22 h"))
        try #require(row.accessibilityPerformPress?() == true)
        try await a923Until("selected workspace opened") { !bench.spy.workspaces.isEmpty }
        #expect(bench.spy.workspaces == [target.workspaceID])
        #expect(!window.isVisible)
    }
}
