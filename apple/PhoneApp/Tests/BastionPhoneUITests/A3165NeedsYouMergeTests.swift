import BastionKit
import Foundation
import Testing

@testable import BastionPhoneUI

@MainActor private func a3165Host(_ id: String) -> PhoneHost {
    var host = NeedsYouChiefSample.host
    host.record.id = id
    host.work = WorkState()
    host.work.organizations = [.with { $0.organizationID = "org"; $0.gitLoginID = "login" }]
    host.work.projects = [.with {
        $0.organizationID = "org"
        $0.projectID = "app"
        $0.kind = .git
        $0.originURL = PhoneShipSample.repository
    }]
    host.work.workspaces = [.with {
        $0.workspaceID = "same"
        $0.projectID = "app"
        $0.branch = "feature"
        $0.name = "Settings"
        $0.state = .ready
    }]
    host.work.progress["same"] = .with {
        $0.workspaceID = "same"
        $0.stage = .readyToMerge
        $0.left = [.with { $0.id = "pr_open"; $0.url = PhoneShipSample.merged.details.pullRequest.url; $0.state = .done }]
    }
    return host
}

@MainActor @Test func a3165_mergesAreNonUrgentAndRespectTheKindAndMachineFilters() throws {
    let queue = NeedsYouValues.of(hosts: [a3165Host("a"), a3165Host("b")], facts: [:], answers: .init(), now: Date())
    #expect(queue.count == 0 && !queue.isEmpty && queue.manyMachines)
    #expect(queue.merges.count == 2 && queue.summary.contains("2 things can wait"))
    #expect(queue.merges.first?.detail.contains("PR #205 · feature") == true)
    var filter = NeedsYouFilter(kind: .decide)
    #expect(filter.apply(to: queue).visible.isEmpty)
    filter.kind = .do
    filter.recordID = "b"
    let matches = filter.apply(to: queue)
    #expect(matches.machines.count == 2 && matches.counts[.all] == 1 && matches.counts[.do] == 1)
    #expect(matches.visible.merges.map(\.id) == [PhoneGitKey(recordID: "b", workspaceID: "same")])
}

@MainActor @Test func a3165_recheckTheSameWorkspaceBranchAndReferenceBeforeOpeningShip() throws {
    var host = a3165Host("a")
    let row = try #require(NeedsYouMerge.rows(on: host).first)
    #expect(row.current(on: [host]))
    #expect(!row.current(on: [a3165Host("b")]))
    host.work.workspaces[0].branch = "new-branch"
    #expect(!row.current(on: [host]))
    host.work.workspaces[0].branch = row.target.branch
    host.work.progress["same"]?.left = []
    #expect(!row.current(on: [host]))
    #expect(NeedsYouMerge.rows(on: host).first?.number == nil)
    host.catchingUp = true
    #expect(NeedsYouMerge.rows(on: host).isEmpty)
    host.catchingUp = false
    host.work.progress["same"]?.stage = .inReview
    #expect(NeedsYouMerge.rows(on: host).isEmpty)
    host.work.progress["same"]?.stage = .readyToMerge
    host.work.progress["same"]?.workspaceID = "elsewhere"
    #expect(NeedsYouMerge.rows(on: host).isEmpty)
    host.work.progress["same"]?.workspaceID = "same"
    host.work.workspaces[0].state = .archived
    #expect(NeedsYouMerge.rows(on: host).isEmpty)
}
