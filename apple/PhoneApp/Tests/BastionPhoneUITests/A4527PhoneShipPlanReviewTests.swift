import Foundation
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor private struct Review4527 {
    let setup: A710Setup
    let source: PhoneReviewSource
    let plan: BNPlan
    let details: BNPullRequestDetails

    init() async throws {
        let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
        let key = PhoneGitKey(recordID: setup.record.id, workspaceID: BastionID.make())
        var snapshot = phoneSnapshot(workspace: key.workspaceID, chat: BastionID.make())
        snapshot.organizations = [.with {
            $0.organizationID = BastionID.make()
            $0.gitLoginID = BastionID.make()
            $0.createdMs = 1
        }]
        snapshot.projects[0].organizationID = snapshot.organizations[0].organizationID
        snapshot.projects[0].projectID = BastionID.make()
        snapshot.projects[0].kind = .git
        snapshot.projects[0].originURL = PhoneShipSample.repository + ".git"
        snapshot.projects[0].createdMs = 2
        snapshot.workspaces[0].projectID = snapshot.projects[0].projectID
        snapshot.workspaces[0].createdMs = 7
        snapshot.workspaces[0].level = .chiefSteers
        let thread = BastionID.make(), reviewer = BastionID.make()
        snapshot.workspaces[0].chiefThreadID = thread
        let chief = BNChiefHome.with {
            $0.projectID = BastionID.make()
            $0.workspaceID = BastionID.make()
        }
        snapshot.chief = chief
        snapshot.projects.append(.with {
            $0.projectID = chief.projectID
            $0.kind = .folder
            $0.chief = true
            $0.createdMs = 3
        })
        snapshot.workspaces.append(.with {
            $0.projectID = chief.projectID
            $0.workspaceID = chief.workspaceID
            $0.createdMs = 4
            $0.state = .ready
        })
        snapshot.chats[0].createdMs = 8
        snapshot.chats[0].agent = "claude"
        snapshot.chats.append(.with {
            $0.chatID = thread
            $0.workspaceID = chief.workspaceID
            $0.state = .idle
            $0.agent = "claude"
            $0.createdMs = 5
        })
        snapshot.chats.append(.with {
            $0.chatID = reviewer
            $0.workspaceID = key.workspaceID
            $0.state = .idle
            $0.agent = "claude"
            $0.createdMs = 9
        })
        var git = PhoneShipSample.git(of: PhoneShipSample.readyID)
        git.branch = snapshot.workspaces[0].branch
        git.pullRequest.reviewDecision = "REVIEW_REQUIRED"
        let step = BNPlanStep.with {
            $0.kind = .review
            $0.state = .done
            $0.chatID = reviewer
            $0.note = "- Check the tie-break rule."
            $0.rounds = 1
        }
        let lane = BNPlanLane.with {
            $0.laneID = BastionID.make()
            $0.state = .inReview
            $0.workspaceID = key.workspaceID
            $0.projectID = snapshot.projects[0].projectID
            $0.pullRequestURL = git.pullRequest.url
            $0.chatID = snapshot.chats[0].chatID
            $0.steps = [step]
        }
        plan = .with {
            $0.planID = BastionID.make()
            $0.threadID = thread
            $0.state = .running
            $0.createdMs = 6
            $0.startedMs = 7
            $0.changedMs = 10
            $0.lanes = [lane]
        }
        snapshot.plans = [plan]
        details = .with { $0.pullRequest = git.pullRequest }
        self.setup = setup
        source = PhoneReviewSource(model: setup.model, key: key)
        await setup.host.set(snapshot: snapshot)
        setup.model.start()
        setup.model.setActive(true, chatID: nil)
        await phoneEventually("Ship received Chief's plan") { source.shipLink?.id.epoch != nil }
        setup.model.gitWatchers[key] = 1
        setup.model.received(.state(workspaceID: key.workspaceID, git), recordID: key.recordID)
    }

    func update(_ edit: (inout BNPlan) -> Void) async throws {
        var incoming = plan
        edit(&incoming)
        try await setup.host.pushHostEvent(.with { $0.planUpserted = incoming })
        let seq = await setup.host.hostSeq
        await phoneEventually("Updated Chief review") { setup.model.hosts.first?.host.seq == seq }
    }

    func read(_ readOn: PhoneMachineLink.ID?, visible: Bool = true) -> PhoneShipPlanReview? {
        guard let values = PhoneRoot.shipValues(of: setup.model, source.key) else { return nil }
        return PhoneShipPlanReview(source, values: values, details: details, readOn: readOn, visible: visible)
    }
}

@MainActor @Test func a4527_historicalReviewCannotClearGitHubRequirementsOrFollowAnotherRead() async throws {
    let scene = try await Review4527()
    defer { Task { await scene.setup.end() } }
    let readOn = try #require(scene.source.shipLink?.id)
    let values = try #require(PhoneRoot.shipValues(of: scene.setup.model, scene.source.key))
    let original = PhoneShip.step(scene.details.pullRequest, git: values.git, base: values.base)
    let review = try #require(scene.read(readOn))
    #expect(review.summary == "Chief plan review completed · 1 round of fixes")
    #expect(review.note == "- Check the tie-break rule.")
    #expect(scene.read(readOn, visible: false) == nil)
    #expect(scene.read(nil) == nil)
    var changed = scene.details
    changed.pullRequest.reviewDecision = "APPROVED"
    #expect(PhoneShipPlanReview(scene.source, values: values, details: changed, readOn: readOn, visible: true) == nil)
    #expect(PhoneShipMergeOffer(scene.source, values: values, details: scene.details, readOn: readOn, method: .merge) == nil)
    #expect(PhoneShip.step(scene.details.pullRequest, git: values.git, base: values.base) == original)
    try await scene.update {
        $0.lanes[0].steps[0].rounds = 0
        $0.lanes[0].steps[0].note = "See .env"
    }
    let first = try #require(scene.read(readOn))
    #expect(first.note == nil && first.summary == "Chief plan review completed")
    scene.setup.model.modelListsConnection[scene.source.key.recordID, default: 0] += 1
    #expect(scene.read(readOn) == nil)
    let commands = await scene.setup.host.commands.filter { if case .setPresence = $0 { false } else { true } }
    #expect(commands.isEmpty)
}

@MainActor @Test func a4527_noReviewWhenTheThreadLaneOrEvidenceIsAmbiguous() async throws {
    let scene = try await Review4527()
    defer { Task { await scene.setup.end() } }
    let readOn = try #require(scene.source.shipLink?.id)
    let edits: [(inout BNPlan) -> Void] = [
        { $0.threadID = BastionID.make() }, { $0.state = .proposed }, { $0.lanes = [] },
        { $0.lanes.append(scene.plan.lanes[0]) }, { $0.lanes[0].projectID = BastionID.make() },
        { $0.lanes[0].workspaceID = BastionID.make() }, { $0.lanes[0].pullRequestURL += "0" },
        { $0.lanes[0].state = .review }, { $0.lanes[0].steps = [] },
        { $0.lanes[0].steps.append(scene.plan.lanes[0].steps[0]) },
        { $0.lanes[0].steps[0].state = .off }, { $0.lanes[0].steps[0].state = .running },
        { $0.lanes[0].steps[0].chatID = scene.plan.lanes[0].chatID },
        { $0.lanes[0].steps[0].chatID = BastionID.make() }
    ]
    for (index, edit) in edits.enumerated() {
        try await scene.update(edit)
        #expect(scene.read(readOn) == nil, "Mutation \(index)")
    }
    try await scene.update { _ in }
    #expect(scene.read(readOn) != nil)
    try await scene.update {
        $0.planID = BastionID.make()
        $0.lanes[0].laneID = BastionID.make()
    }
    #expect(scene.read(readOn) == nil)
}

#if os(macOS)
import AppKit
import SwiftUI

@MainActor @Test func a4527_noteIsPrivateUntilTheOwnerRevealsTheCurrentReview() async throws {
    let scene = try await Review4527()
    defer { Task { await scene.setup.end() } }
    let readOn = try #require(scene.source.shipLink?.id)
    let review = try #require(scene.read(readOn))
    let note = try #require(review.note)
    let card = PhoneShipPlanReviewCard(review: review, current: { scene.read(readOn) }).frame(width: PhoneTheme.Drawer.width)
    let (window, view) = PhoneSnapshot.laidOutView(of: card, dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    // AppKit can publish static SwiftUI text as the AX value with an empty label.
    func spoken(_ node: A3012Node) -> String? {
        let value: (() -> Any?)? = node.object.accessibilityValue
        let label = node.object.accessibilityLabel?() ?? ""
        return label.isEmpty ? value?() as? String : label
    }
    func hasNote() -> Bool {
        view.layoutSubtreeIfNeeded()
        return a3012Nodes(view).contains { spoken($0) == note }
    }
    let nodes = a3012Nodes(view)
    #expect(nodes.contains { $0.id == "ship.planReview" && spoken($0) == review.summary })
    #expect(!hasNote())
    let toggle = try #require(nodes.first { $0.id == "ship.planReview.toggle" })
    #expect(toggle.press())
    await phoneEventually("Owner can read the review note") { hasNote() }
    let hide = try #require(a3012Nodes(view).first { $0.id == "ship.planReview.toggle" })
    #expect(hide.press())
    await phoneEventually("Hiding the note removes it from VoiceOver") { !hasNote() }
    let stale = try #require(a3012Nodes(view).first { $0.id == "ship.planReview.toggle" })
    try await scene.update { $0.lanes[0].steps[0].state = .off }
    #expect(stale.press())
    view.layoutSubtreeIfNeeded()
    #expect(!hasNote())
}
#endif
