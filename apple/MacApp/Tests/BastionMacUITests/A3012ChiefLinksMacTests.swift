import Foundation
import Testing

@testable import BastionKit
@testable import BastionMacUI

// Card A3012, the follow-up of a security review, on the Mac: the PR address that a host gives with an item of Chief
// or a lane of a plan opens only when `ChiefLinks` takes it. One that it refuses opens nothing, and the page says no
// PR number for it.

@MainActor
private final class A3012Opened {
    var addresses: [String] = []
}

@MainActor
@Test func a3012_needsYouOpensOnlyAPullRequestThatChiefLinksTakes() {
    let opened = A3012Opened()
    let work = NeedsYouWork(
        model: nil, source: NeedsYouWorkSource(hosts: { [] }, run: { _, _ in nil }, openAddress: { opened.addresses.append($0.absoluteString) }))
    for refused in ["javascript:alert(1)", "http://github.com/bern-builds/bastion/pull/176", "https://user@evil.example/", "https:///x/y/pull/1"] {
        work.openAddress(refused)
    }
    #expect(opened.addresses.isEmpty)
    work.openAddress(ChiefSamples.pullRequest(176))
    work.openAddress("https://gitlab.com/bern-builds/bastion/-/merge_requests/42")
    #expect(opened.addresses == [ChiefSamples.pullRequest(176), "https://gitlab.com/bern-builds/bastion/-/merge_requests/42"])
    // The words of its button.
    #expect(NeedsYouChiefWords.pullRequest(ChiefSamples.pullRequest(176)) == "PR #176")
    #expect(NeedsYouChiefWords.pullRequest("javascript:alert(1)") == "the PR")
}

@MainActor
@Test func a3012_aPlanOpensOnlyAPullRequestThatChiefLinksTakes() throws {
    var plan = ChiefSamples.plan()
    let share = try #require(plan.lanes.firstIndex { $0.laneID == ChiefSamples.shareLaneID })
    let box = try #require(PlanLayout(plan).columns.first { $0.lane.laneID == ChiefSamples.shareLaneID }?.boxes.first)
    // Its PR is open: a click on its task opens it.
    let pr = try #require(URL(string: ChiefSamples.pullRequest(181)))
    #expect(PlanOpen.of(box, lane: plan.lanes[share], plan: plan) == .pullRequest(pr))
    // An address that the check refuses: the click opens the lane's workspace instead, and the lane says no PR number.
    for refused in ["javascript:alert(1)", "http://github.com/bern-builds/bastion/pull/181", "https://github.com@evil.example/a/b/pull/1"] {
        plan.lanes[share].pullRequestURL = refused
        #expect(PlanOpen.of(box, lane: plan.lanes[share], plan: plan) == .workspace(workspaceID: "ws-plan-share", chatID: "chat-plan-share"))
        #expect(PlanPageWords.laneMeta(plan.lanes[share], project: "Bastion") == "Bastion · 1 PR")
    }
}
