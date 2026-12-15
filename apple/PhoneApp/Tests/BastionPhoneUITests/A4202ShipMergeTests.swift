import Foundation
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

#if DEBUG || targetEnvironment(simulator)
private actor MergeRequests {
    private(set) var commands: [BNCommand] = []
    func hold(_ command: BNCommand) -> Bool {
        switch command.body {
        case .preparePullMerge?, .confirmPullMerge?:
            commands.append(command)
            return true
        case .mergePullRequest?:
            Issue.record("Unchecked merge was sent")
            return false
        default: return false
        }
    }
}

private struct MergeDialer: TransportDialer {
    let host: PhoneTestHost
    let requests: MergeRequests
    var endpoint: URL? { phoneTestURL }
    func dial() async throws -> any Transport {
        Link(inner: try await PhoneTestDialer(host: host).dial(), requests: requests)
    }
    struct Link: Transport {
        let inner: any Transport
        let requests: MergeRequests
        func send(_ frame: Data) async throws {
            if case .message(let request) = try FrameCodec.decodeFromClient(frame),
               case .command(let command)? = request.body, await requests.hold(command) { return }
            try await inner.send(frame)
        }
        func receive() async throws -> Data? { try await inner.receive() }
        func close() async { await inner.close() }
    }
}

@MainActor private final class MergeScene {
    let merge = PhoneShipMerge()
    let source: PhoneReviewSource
    let requests: MergeRequests
    let host: PhoneTestHost
    let readOn: PhoneMachineLink.ID
    var details = BNPullRequestDetails()
    var method: BNMergeMethod = .squash
    var visible = true
    var refreshed = 0

    init(_ source: PhoneReviewSource, host: PhoneTestHost, requests: MergeRequests) throws {
        self.source = source
        self.host = host
        self.requests = requests
        readOn = try #require(source.shipLink?.id)
        source.model.gitWatchers[source.key] = 1
        var git = PhoneShipSample.git(of: PhoneShipSample.readyID)
        git.branch = try #require(source.shipLink?.host.work.workspaces.first?.branch)
        details.pullRequest = git.pullRequest
        publish(git)
    }

    func publish(_ git: BNGitState) {
        source.model.received(.state(workspaceID: source.key.workspaceID, git), recordID: source.key.recordID)
    }

    var offer: PhoneShipMergeOffer? {
        guard visible, let values = PhoneRoot.shipValues(of: source.model, source.key) else { return nil }
        return PhoneShipMergeOffer(source, values: values, details: details, readOn: readOn, method: method)
    }

    func start(_ offer: PhoneShipMergeOffer) {
        merge.prepare(offer, visit: merge.visit, source: source, current: { self.offer })
    }

    func confirm(_ review: PhoneShipMerge.Review) {
        merge.confirm(review, source: source, current: { self.offer },
                      visible: { self.visible }, refresh: { self.refreshed += 1 })
    }

    func request(_ index: Int) async throws -> BNCommand {
        await phoneEventually("checked merge request") { await self.requests.commands.count > index }
        let commands = await requests.commands
        try #require(commands.indices.contains(index))
        return commands[index]
    }

    func answer(_ index: Int, _ result: BNCommandResult.OneOf_Result) async throws {
        var message = BNHostMessage()
        message.commandResult.commandID = try await request(index).commandID
        message.commandResult.result = result
        try await host.push(message)
        await phoneEventually("merge command finished") { !self.merge.busy }
    }

    func prepare(_ index: Int = 0) async throws -> PhoneShipMerge.Review {
        let offer = try #require(self.offer)
        start(offer)
        start(offer)
        let command = try await request(index)
        let asked = command.preparePullMerge
        var target = offer.identity.target
        #expect(asked.workspaceID == source.key.workspaceID && asked.workspaceCreatedMs == target.workspaceCreatedMs)
        #expect(asked.number == details.pullRequest.number)
        target.head = "abcdef1234567890abcdef1234567890abcdef12"
        target.base = "release"
        try await answer(index, .pullMergeTarget(target))
        return try #require(merge.review)
    }

    func post(_ event: BNHostEvent) async throws {
        try await host.pushHostEvent(event)
        let seq = await host.hostSeq
        await phoneEventually("current host state") { self.source.model.hosts.first?.host.seq == seq }
    }
}

@MainActor private func withMergeScene(_ run: @MainActor (MergeScene) async throws -> Void) async throws {
    let host = PhoneTestHost()
    let keys = MemoryDeviceKeys()
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let record = try await pairedRecord(host: host, keys: keys)
    try folder.records.save([record])
    let key = PhoneGitKey(recordID: record.id, workspaceID: BastionID.make())
    var snapshot = phoneSnapshot(workspace: key.workspaceID)
    var owner = BNOrganization()
    owner.organizationID = BastionID.make()
    owner.gitLoginID = BastionID.make()
    owner.createdMs = 1
    snapshot.organizations = [owner]
    snapshot.projects[0].organizationID = owner.organizationID
    snapshot.projects[0].projectID = BastionID.make()
    snapshot.projects[0].kind = .git
    snapshot.projects[0].originURL = PhoneShipSample.repository + ".git"
    snapshot.projects[0].createdMs = 2
    snapshot.workspaces[0].projectID = snapshot.projects[0].projectID
    snapshot.workspaces[0].createdMs = 3
    var status = try #require(NeedsYouFixture.progress(nowMs: NeedsYouFixture.updatedMs).first { $0.workspaceID == PhoneShipSample.readyID })
    status.workspaceID = key.workspaceID
    snapshot.workspaceProgress = [status]
    await host.set(snapshot: snapshot)
    let requests = MergeRequests()
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(),
        colorFor: { _ in "#4ade80" }, build: "test", makeDialer: { _ in MergeDialer(host: host, requests: requests) },
        hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    model.setActive(true, chatID: nil)
    let source = PhoneReviewSource(model: model, key: key)
    await phoneEventually("current workspace") { source.shipLink?.id.epoch != nil }
    do { try await run(MergeScene(source, host: host, requests: requests)) }
    catch {
        await model.stop()
        throw error
    }
    await model.stop()
}

@MainActor @Test func a4202_prepareReviewCancelAndOnlyThenConfirmTheExactCommit() async throws {
    try await withMergeScene { scene in
        let first = try await scene.prepare()
        #expect(first.question == "Squash and merge pull request #205 into release?")
        #expect(first.message.contains(first.target.repo) && first.message.contains(first.target.head))
        #expect(first.message.contains(first.target.branch))
        scene.merge.dismiss()
        scene.confirm(first)
        #expect(await scene.requests.commands.count == 1)
        scene.method = .rebase
        let second = try await scene.prepare(1)
        scene.confirm(first)
        scene.confirm(second)
        scene.confirm(second)
        let command = try await scene.request(2)
        #expect(command.confirmPullMerge.target == second.target && command.confirmPullMerge.method == .rebase)
        // The git notification can win the race with command_result.
        var git = try #require(scene.source.model.gits[scene.source.key]?.state)
        git.pullRequest.state = .merged
        scene.publish(git)
        try await scene.answer(2, .pullRequest(git.pullRequest))
        #expect(scene.refreshed == 1 && scene.merge.message == nil)
        #expect(await scene.requests.commands.count == 3)
    }
}

@MainActor @Test func a4202_revalidateMethodBranchReviewBusyOwnerAndVisit() async throws {
    try await withMergeScene { scene in
        let selected = try await scene.prepare()
        scene.method = .merge
        scene.confirm(selected)
        #expect(scene.merge.review == nil)
        scene.method = .squash
        scene.details.pullRequest.reviewDecision = "CHANGES_REQUESTED"
        #expect(scene.offer == nil)
        scene.details.pullRequest = selected.offer.details.pullRequest
        let original = try #require(scene.source.model.gits[scene.source.key]?.state)
        var changed = original
        changed.branch += "-other"
        scene.publish(changed)
        #expect(scene.offer == nil)
        scene.publish(original)
        var chat = try #require(scene.source.shipLink?.host.work.chats.first)
        chat.state = .running
        try await scene.post(.with { $0.chatUpserted = chat })
        #expect(scene.offer == nil)
        chat.state = .idle
        try await scene.post(.with { $0.chatUpserted = chat })
        let reviewed = try await scene.prepare(1)
        var owner = try #require(scene.source.shipLink?.host.work.organizations.first)
        owner.gitLoginID = BastionID.make()
        try await scene.post(.with { $0.organizationUpserted = owner })
        #expect(scene.offer != nil && scene.offer != selected.offer)
        scene.confirm(reviewed)
        scene.merge.dismiss()
        let next = try await scene.prepare(2)
        scene.visible = false
        scene.confirm(next)
        scene.merge.dismiss()
        scene.visible = true
        scene.confirm(next)
        #expect(!scene.merge.busy && !scene.merge.attempted)
        #expect(await scene.requests.commands.count == 3)
    }
}

@MainActor @Test func a4202_anOldHostAndARefusalCannotFallBackOrLeakDiagnostics() async throws {
    try await withMergeScene { scene in
        let offer = try #require(scene.offer)
        scene.start(offer)
        try await scene.answer(0, .done(BNDone()))
        #expect(scene.merge.review == nil && scene.merge.message != nil)
        let selected = try await scene.prepare(1)
        scene.confirm(selected)
        try await scene.answer(2, .error(.with { $0.code = .failedPrecondition; $0.message = "Private diagnostics" }))
        #expect(scene.merge.message?.contains("Private") == false)
        scene.start(offer)
        #expect(!scene.merge.busy && scene.refreshed == 0)
        #expect(await scene.requests.commands.count == 3)
    }
}

@MainActor @Test func a4202_anOpenOrUnconfirmedMergeIsNeverReportedAsMerged() async throws {
    for open in [true, false] {
        try await withMergeScene { scene in
            let selected = try await scene.prepare()
            scene.confirm(selected)
            try await scene.answer(1, open ? .pullRequest(scene.details.pullRequest) : .done(BNDone()))
            let message = try #require(scene.merge.message)
            #expect(message.contains(open ? "still open" : "did not confirm"))
            #expect(scene.refreshed == 0 && scene.merge.attempted)
        }
    }
}

@MainActor @Test func a4202_retiredPreparationAndLateSuccessCannotReplaceTheNextVisit() async throws {
    try await withMergeScene { scene in
        let offer = try #require(scene.offer)
        scene.start(offer)
        _ = try await scene.request(0)
        scene.merge.dismiss()
        var old = offer.identity.target
        old.head = "abcdef1234567890abcdef1234567890abcdef12"
        old.base = "other"
        try await scene.answer(0, .pullMergeTarget(old))
        let fresh = try await scene.prepare(1)
        #expect(fresh.target.base == "release")
        scene.confirm(fresh)
        _ = try await scene.request(2)
        scene.visible = false
        scene.merge.dismiss()
        var merged = scene.details.pullRequest
        merged.state = .merged
        try await scene.answer(2, .pullRequest(merged))
        #expect(scene.refreshed == 0 && scene.merge.review == nil)
    }
}

@MainActor @Test func a4202_fixtureUsesTheCheckedCommandsWithItsOriginalNavigationIDs() async throws {
    let folder = try PhoneTempFolder().make()
    try folder.records.save([FixtureHost.record])
    let world = FixtureWorld()
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: try FixtureHost.keys(), life: FakeLife(), names: FakeName(),
        colorFor: { _ in "#4ade80" }, build: "test",
        makeDialer: { _ in NeedsYouFixture.dialer(FixtureDialer(world: world), setupFailed: false) },
        hasTailnet: { true }, timing: phoneTestTiming)
    defer { Task { await model.stop(); folder.remove() } }
    let key = PhoneGitKey(recordID: FixtureHost.recordID, workspaceID: PhoneShipSample.readyID)
    let source = PhoneReviewSource(model: model, key: key)
    model.start()
    model.setActive(true, chatID: nil)
    await phoneEventually("paired sample") { source.shipLink?.id.epoch != nil }
    model.watchGit(key)
    await phoneEventually("watched sample") { model.gits[key]?.state?.hasPullRequest == true }
    let details = try await model.readPullRequest(key)
    let readOn = try #require(source.shipLink?.id)
    @MainActor func current() -> PhoneShipMergeOffer? {
        guard let values = PhoneRoot.shipValues(of: model, key) else { return nil }
        return PhoneShipMergeOffer(source, values: values, details: details, readOn: readOn, method: .squash)
    }
    let offer = try #require(current())
    let merge = PhoneShipMerge()
    merge.prepare(offer, visit: merge.visit, source: source, current: current)
    await phoneEventually("prepared sample") { !merge.busy }
    let review = try #require(merge.review)
    #expect(review.question == "Squash and merge pull request #205 into main?")
    #expect(await world.readPull(key.workspaceID)?.pullRequest.state == .open)
    merge.confirm(review, source: source, current: current, visible: { true }, refresh: {})
    await phoneEventually("confirmed sample") { !merge.busy && model.gits[key]?.state?.pullRequest.state == .merged }
    #expect(merge.message == nil)
    model.unwatchGit(key)
}
#endif
