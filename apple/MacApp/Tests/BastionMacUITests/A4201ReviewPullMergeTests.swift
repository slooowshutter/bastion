import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

private struct A4201Mac: Sendable {
    let identity = BNPullMergeTarget.with {
        $0.workspaceID = BastionID.make()
        $0.workspaceCreatedMs = 20
        $0.projectID = BastionID.make()
        $0.projectCreatedMs = 10
        $0.organizationID = BastionID.make()
        $0.gitLoginID = BastionID.make()
        $0.repo = "studio/invoices"
        $0.branch = "feature/totals"
        $0.base = "release"
        $0.number = 12
        $0.head = String(repeating: "a", count: 40)
    }
    let reads = Shared<[BNPreparePullMerge]>([])
    let writes = Shared<[BNConfirmPullMerge]>([])
    let unexpected = Shared(0)
    let unsupported = Shared(false)
    let mismatch = Shared(false)
    let uncertain = Shared(false)
    let queued = Shared(false)

    var git: BNGitState {
        .with {
            $0.branch = identity.branch
            $0.pullRequest.number = identity.number
            $0.pullRequest.url = "https://github.com/\(identity.repo)/pull/\(identity.number)"
            $0.pullRequest.state = .open
            $0.pullRequest.reviewDecision = "APPROVED"
            $0.pullRequest.mergeState = "CLEAN"
            $0.pullRequest.checksPassed = 1
            $0.pullRequest.checks = [.with { $0.name = "Totals"; $0.state = .passed }]
        }
    }

    var snapshot: BNHostSnapshot {
        .with { state in
            state.gitLogins = [.with { $0.gitLoginID = identity.gitLoginID; $0.state = .loggedIn }]
            state.organizations = [.with {
                $0.organizationID = identity.organizationID; $0.name = "Studio"; $0.gitLoginID = identity.gitLoginID
            }]
            state.projects = [.with {
                $0.projectID = identity.projectID; $0.organizationID = identity.organizationID; $0.name = "Invoices"
                $0.kind = .git; $0.createdMs = identity.projectCreatedMs; $0.originURL = "https://github.com/\(identity.repo).git"
                $0.settings.baseBranch = "main"
            }]
            state.workspaces = [.with {
                $0.workspaceID = identity.workspaceID; $0.projectID = identity.projectID; $0.name = "Totals"
                $0.createdMs = identity.workspaceCreatedMs; $0.state = .ready; $0.branch = identity.branch
            }]
            state.workspaceProgress = [.with {
                $0.workspaceID = identity.workspaceID; $0.stage = .readyToMerge; $0.waitsOn = .you; $0.updatedMs = 30
                $0.left = ["agent_done", "committed", "questions", "pr_open", "merge"].map { id in
                    .with {
                        $0.id = id
                        $0.state = id == "merge" ? .notDone : .done
                        if id == "pr_open" || id == "merge" { $0.url = git.pullRequest.url }
                    }
                }
            }]
        }
    }

    func answer(_ command: BNCommand) -> BNCommandResult.OneOf_Result? {
        switch command.body {
        case .readPullRequest:
            return .pullRequestDetails(.with { $0.pullRequest = git.pullRequest })
        case .preparePullMerge(let request):
            reads.change { $0.append(request) }
            if unsupported.value { return a35Error(.invalidArgument, "unsupported") }
            var target = identity
            if mismatch.value { target.branch = "feature/replaced" }
            return .pullMergeTarget(target)
        case .confirmPullMerge(let request):
            writes.change { $0.append(request) }
            if uncertain.value { return a35Error(.toolFailed, "Internal fixture detail") }
            var result = git.pullRequest
            if !queued.value { result.state = .merged }
            return .pullRequest(result)
        case .mergePullRequest, .sendPrompt, .createPullRequest, .pushBranch:
            unexpected.change { $0 += 1 }
            return nil
        case .diffWorkspace: return .diff(BNWorkspaceDiff())
        default: return nil
        }
    }
}

@MainActor private struct A4201Scene {
    let mac: A4201Mac
    let app: AppModel
    let root: NSView
    var status: String? { text(root, "review.activity.status") }

    func button(_ key: String) throws -> SheetFootButton {
        root.layoutSubtreeIfNeeded()
        let button = try #require(find(root, "review.activity.merge." + key) as? SheetFootButton)
        button.scrollToVisible(button.bounds)
        root.layoutSubtreeIfNeeded()
        return button
    }

    func review() async throws {
        let control = try button("review")
        control.performClick(nil)
        control.onPress?()
        try await a35Until("the exact base and commit") {
            find(root, "review.activity.merge.head") != nil || status != nil
        }
    }

    func confirm(_ key: String = "squash") async throws -> SheetFootButton {
        try await review()
        try button(key).performClick(nil)
        return try button("confirm")
    }
}

@MainActor private func a4201Scene(_ test: @MainActor (A4201Scene) async throws -> Void) async throws {
    let mac = A4201Mac()
    try await withFixApp(snapshot: mac.snapshot, answer: { mac.answer($0) }) { app, host in
        host.controller.feed.attach(app)
        try await a35Until("the workspace and review progress") { app.hosts["rec-box"]?.work.progress[mac.identity.workspaceID] != nil }
        app.work.show(workspaceID: mac.identity.workspaceID, onHost: "rec-box")
        host.controller.home.leave()
        app.review.openDrawer(.checks)
        app.review.receive(.state(workspaceID: mac.identity.workspaceID, mac.git), from: "rec-box")
        app.review.refresh()
        host.rootView.layoutSubtreeIfNeeded()
        try #require(press(host.rootView, "review.activity.toggle"))
        try await a35Until("the explicit merge review control") { find(host.rootView, "review.activity.merge.review") != nil }
        #expect(mac.reads.value.isEmpty && mac.writes.value.isEmpty)
        try await test(A4201Scene(mac: mac, app: app, root: host.rootView))
        #expect(mac.unexpected.value == 0 && host.controller.window?.isVisible != true)
    }
}

@MainActor @Test func a4201_onlyASeparateConfirmationMergesTheDisplayedHeadOnce() async throws {
    try await a4201Scene { scene in
        let target = scene.mac.identity
        try await scene.review()
        let request = try #require(scene.mac.reads.value.first)
        #expect(scene.mac.reads.value.count == 1 && request.workspaceID == target.workspaceID)
        #expect(request.number == target.number && request.workspaceCreatedMs == target.workspaceCreatedMs)
        let branch = try #require(text(scene.root, "review.activity.merge.branch"))
        #expect(branch.contains(target.repo) && branch.contains(target.branch) && branch.contains("Into release"))
        #expect(text(scene.root, "review.activity.merge.head")?.contains(target.head) == true)
        #expect(find(scene.root, "review.activity.merge.confirm") == nil)
        for key in ["squash", "merge", "rebase"] { try scene.button(key).performClick(nil) }
        #expect(text(scene.root, "review.activity.merge.question")?.contains("Rebase and merge into release") == true)
        let button = try scene.button("confirm")
        #expect(button.keyEquivalent.isEmpty && button.focusRingType == .exterior)
        #expect(button.accessibilityLabel() == "Confirm merge")
        #expect(scene.mac.writes.value.isEmpty)
        button.performClick(nil)
        button.onPress?()
        try await a35Until("the confirmed merge result") { scene.status != nil }
        #expect(scene.status == "Merged on GitHub.")
        let command = try #require(scene.mac.writes.value.first)
        #expect(scene.mac.writes.value.count == 1 && command.target == target && command.method == .rebase)
    }
}

@MainActor @Test func a4201_aCoveredOldOrReplacedConfirmationCannotDispatch() async throws {
    try await a4201Scene { scene in
        let old = try await scene.confirm()
        let cover = NSView(frame: scene.root.bounds)
        scene.root.addSubview(cover)
        old.onPress?()
        cover.removeFromSuperview()
        old.isHidden = true
        old.onPress?()
        old.isHidden = false
        try scene.button("merge").performClick(nil)
        old.onPress?()
        let newest = try scene.button("confirm")
        scene.app.hosts["rec-box"]?.work.progress[scene.mac.identity.workspaceID]?.updatedMs += 1
        newest.onPress?()
        #expect(scene.status?.contains("changed") == true)
        #expect(scene.mac.writes.value.isEmpty)
    }
}

@MainActor @Test(arguments: [true, false])
func a4201_refusedOrRetargetedPreparationNeverOffersAConfirmation(_ old: Bool) async throws {
    try await a4201Scene { scene in
        scene.mac.unsupported.change { $0 = old }
        scene.mac.mismatch.change { $0 = !old }
        try await scene.review()
        #expect(scene.status != nil && find(scene.root, "review.activity.merge.squash") == nil)
        #expect(scene.mac.writes.value.isEmpty)
    }
}

@MainActor @Test(arguments: [true, false])
func a4201_uncertainDeliveryAndAnOpenRequestNeverClaimSuccessOrRetry(_ queued: Bool) async throws {
    try await a4201Scene { scene in
        scene.mac.queued.change { $0 = queued }
        scene.mac.uncertain.change { $0 = !queued }
        let button = try await scene.confirm()
        button.performClick(nil)
        try await a35Until("the actual outcome") { scene.status != nil }
        let status = try #require(scene.status)
        #expect(status.contains(queued ? "still open" : "not confirmed"))
        #expect(!status.contains("Internal fixture detail"))
        button.onPress?()
        #expect(scene.mac.writes.value.count == 1)
    }
}

@MainActor @Test func a4201_closingTheReviewRetiresACommitAndAnOlderProtocolCannotPrepare() async throws {
    try await a4201Scene { scene in
        let retired = try await scene.confirm()
        try #require(press(scene.root, "review.activity.toggle"))
        try #require(press(scene.root, "review.activity.toggle"))
        try await a35Until("the fresh review") { find(scene.root, "review.activity.merge.review") != nil }
        retired.onPress?()
        let current = try scene.button("review")
        scene.app.pairing.receive(.welcome(.with { $0.protocol = Limits.protocolVersionMin }), fromHost: "rec-box")
        current.onPress?()
        #expect(scene.mac.reads.value.count == 1 && scene.mac.writes.value.isEmpty)
    }
}

@MainActor @Test func a4201_theExistingHeaderStillOnlySendsItsAgentPrompt() async throws {
    try await a4201Scene { scene in
        var sent = [String]()
        scene.app.review.sendPrompt = { prompt, _ in sent.append(prompt) }
        scene.app.review.send(PullRequestBarAction.run(.merge))
        try await a35Until("the existing header prompt") { !sent.isEmpty }
        #expect(sent.first == WorkspaceAction.merge.prompt(base: "main", number: scene.mac.identity.number))
        #expect(scene.mac.reads.value.isEmpty && scene.mac.writes.value.isEmpty)
    }
}
