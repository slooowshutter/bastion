import Foundation
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor private struct Writes4240 {
    let setup: A710Setup
    let source: PhoneReviewSource
    let snapshot: BNHostSnapshot
    let git: BNGitState

    init() async throws {
        let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
        let key = PhoneGitKey(recordID: setup.record.id, workspaceID: BastionID.make())
        var snapshot = phoneSnapshot(workspace: key.workspaceID)
        snapshot.organizations = [.with {
            $0.organizationID = BastionID.make()
            $0.gitLoginID = BastionID.make()
            $0.createdMs = 1
        }]
        snapshot.projects[0].organizationID = snapshot.organizations[0].organizationID
        snapshot.projects[0].projectID = BastionID.make()
        snapshot.projects[0].kind = .git
        snapshot.projects[0].originURL = PhoneShipSample.repository + ".git"
        snapshot.projects[0].settings.baseBranch = "release"
        snapshot.projects[0].createdMs = 2
        snapshot.workspaces[0].projectID = snapshot.projects[0].projectID
        snapshot.workspaces[0].createdMs = 3
        snapshot.workspaces[0].branch = "topic/caf\u{e9}"
        var git = PhoneShipSample.git(ahead: 3, unpushed: 2)
        git.branch = snapshot.workspaces[0].branch
        self.setup = setup
        self.source = PhoneReviewSource(model: setup.model, key: key)
        self.snapshot = snapshot
        self.git = git
        await setup.host.set(snapshot: snapshot)
        setup.model.start()
        setup.model.setActive(true, chatID: nil)
        await phoneEventually("Current Ship workspace") { source.shipLink?.id.epoch != nil }
        publish(git)
    }

    func publish(_ state: BNGitState) {
        setup.model.gitWatchers[source.key] = 1
        setup.model.received(.state(workspaceID: source.key.workspaceID, state), recordID: source.key.recordID)
    }

    func post(_ event: BNHostEvent) async throws {
        try await setup.host.pushHostEvent(event)
        let seq = await setup.host.hostSeq
        await phoneEventually("Updated project or workspace") { setup.model.hosts.first?.host.seq == seq }
    }

    func review() throws -> PhoneShipWriteTarget {
        let values = try #require(PhoneRoot.shipValues(of: source.model, source.key))
        return try #require(PhoneShipWriteTarget(source, values: values))
    }

    func push(force: Bool = false) -> BNCommand.OneOf_Body {
        .pushBranch(.with { $0.workspaceID = source.key.workspaceID; $0.force = force })
    }

    var create: BNCommand.OneOf_Body {
        .createPullRequest(.with {
            $0.workspaceID = source.key.workspaceID
            $0.title = "Review the new branch"
            $0.body = "Edited before sending"
            $0.draft = true
        })
    }

    func reject(_ target: PhoneShipWriteTarget, _ command: BNCommand.OneOf_Body, active: Bool = true) async {
        await #expect(throws: PhoneShipWriteTarget.changed) {
            try await target.send(command, on: source, active: { active })
        }
    }

    var writes: [BNCommand.OneOf_Body] {
        get async { await setup.host.commands.filter { if case .setPresence = $0 { false } else { true } } }
    }
}

@MainActor @Test func a4240_onlyTheReviewedWorkspaceAndActiveVisitCanSend() async throws {
    let scene = try await Writes4240()
    defer { Task { await scene.setup.end() } }
    let target = try scene.review()
    let force = scene.push(force: true)
    for body in [scene.push(), force, scene.create] { await scene.reject(target, body, active: false) }
    await scene.reject(target, .pushBranch(.with { $0.workspaceID = BastionID.make() }))
    await scene.reject(target, .createPullRequest(.with { $0.workspaceID = BastionID.make() }))
    await scene.reject(target, .mergePullRequest(.with { $0.workspaceID = scene.source.key.workspaceID }))
    let other = PhoneReviewSource(model: scene.setup.model,
                                  key: PhoneGitKey(recordID: BastionID.make(), workspaceID: scene.source.key.workspaceID))
    await #expect(throws: PhoneShipWriteTarget.changed) {
        try await target.send(scene.create, on: other, active: { true })
    }
    scene.setup.model.setActive(false, chatID: nil)
    await scene.reject(target, force)
    scene.setup.model.setActive(true, chatID: nil)
    #expect(await scene.writes.isEmpty)
    try await target.send(scene.push(), on: scene.source, active: { true })
    try await target.send(scene.create, on: scene.source, active: { true })
    #expect(await scene.writes == [scene.push(), scene.create])
    var created = scene.git
    created.unpushed = 0
    created.pullRequest = PhoneShipSample.pullRequest(7)
    scene.publish(created)
    let updated = try scene.review()
    #expect(updated != target && updated.sameBranch(as: target))
}

@MainActor @Test func a4240_recheckEligibilityEvenForAValidVisit() async throws {
    let scene = try await Writes4240()
    defer { Task { await scene.setup.end() } }
    let target = try scene.review()
    let changes: [(inout BNGitState) -> Void] = [
        { $0.branch += "-other" }, { $0.noOrigin = true }, { $0.ahead += 1 }, { $0.behind += 1 },
        { $0.unpushed = 0 }, { $0.pullRequest = PhoneShipSample.pullRequest(7) }
    ]
    for edit in changes {
        var git = scene.git
        edit(&git)
        scene.publish(git)
        await scene.reject(target, scene.push(force: true))
        await scene.reject(target, scene.create)
    }
    var git = scene.git
    git.unpushed = 0
    git.ahead = 0
    scene.publish(git)
    let empty = try scene.review()
    await scene.reject(empty, scene.push())
    await scene.reject(empty, scene.create)
    git = scene.git
    git.pullRequest = PhoneShipSample.pullRequest(7, state: .merged)
    scene.publish(git)
    let merged = try scene.review()
    await scene.reject(merged, scene.push(force: true))
    await scene.reject(merged, scene.create)
    git = scene.git
    git.prError = "Unavailable"
    scene.publish(git)
    await scene.reject(target, scene.create)
    git = scene.git
    git.fetchError = "Unavailable"
    scene.publish(git)
    await scene.reject(target, scene.create)
    scene.publish(scene.git)
    scene.setup.model.received(.ended(workspaceID: scene.source.key.workspaceID, code: .notFound, message: "Ended"),
                               recordID: scene.source.key.recordID)
    await scene.reject(target, scene.create)
    #expect(await scene.writes.isEmpty)
}

@MainActor @Test func a4240_forceAndCreateFollowTheExactOwnerBranchAndIncarnation() async throws {
    let scene = try await Writes4240()
    defer { Task { await scene.setup.end() } }
    let original = try scene.review()
    let owner = BNHostEvent.with { $0.organizationUpserted = scene.snapshot.organizations[0] }
    let project = BNHostEvent.with { $0.projectUpserted = scene.snapshot.projects[0] }
    let space = BNHostEvent.with { $0.workspaceUpserted = scene.snapshot.workspaces[0] }
    var other = owner.organizationUpserted
    other.organizationID = BastionID.make()
    try await scene.post(.with { $0.organizationUpserted = other })
    func verify(_ restore: BNHostEvent, edit: (inout BNHostEvent) -> Void) async throws {
        var change = restore
        edit(&change)
        try await scene.post(change)
        let current = try scene.review()
        #expect(!current.sameBranch(as: original))
        await scene.reject(original, scene.push(force: true))
        await scene.reject(original, scene.create)
        try await scene.post(restore)
        #expect(try scene.review() == original)
    }
    try await verify(owner) { $0.organizationUpserted.gitLoginID = BastionID.make() }
    try await verify(owner) { $0.organizationUpserted.createdMs += 1 }
    try await verify(project) { $0.projectUpserted.organizationID = other.organizationID }
    try await verify(project) { $0.projectUpserted.settings.baseBranch = "main" }
    try await verify(project) { $0.projectUpserted.originURL = "https://github.com/other/project" }
    try await verify(project) { $0.projectUpserted.createdMs += 1 }
    try await verify(space) { $0.workspaceUpserted.createdMs += 1 }
    var git = scene.git
    git.branch = "topic/cafe\u{301}"
    var renamed = space
    renamed.workspaceUpserted.branch = git.branch
    try await scene.post(renamed)
    scene.publish(git)
    let current = try scene.review()
    #expect(!current.sameBranch(as: original))
    await scene.reject(original, scene.push(force: true))
    await scene.reject(original, scene.create)
    #expect(await scene.writes.isEmpty)
}

@MainActor @Test func a4240_sameWorkspaceAfterReconnectReplacementOrDuplicatePairingIsANewTarget() async throws {
    let scene = try await Writes4240()
    defer { Task { await scene.setup.end() } }
    let model = scene.setup.model
    let first = try scene.review()
    model.unwatchGit(scene.source.key)
    await scene.setup.host.dropAll()
    await phoneEventually("New command generation") {
        guard let id = scene.source.shipLink?.id else { return false }
        return id.epoch != nil && id.commandGeneration != first.machine.commandGeneration
    }
    scene.publish(scene.git)
    let reconnected = try scene.review()
    #expect(reconnected.machine.source.connection == first.machine.source.connection)
    await scene.reject(first, scene.push(force: true))
    await scene.reject(first, scene.create)
    model.unwatchGit(scene.source.key)
    model.add(scene.setup.record)
    await phoneEventually("Replaced connection") {
        guard let id = scene.source.shipLink?.id else { return false }
        return id.epoch != nil && id.source.connection != reconnected.machine.source.connection
    }
    scene.publish(scene.git)
    let replacement = try scene.review()
    await scene.reject(reconnected, scene.create)
    await scene.reject(first, scene.push(force: true))
    var duplicate = scene.setup.record
    duplicate.id = BastionID.make()
    duplicate.deviceID = BastionID.make()
    model.add(duplicate)
    #expect(scene.source.shipLink == nil)
    await scene.reject(replacement, scene.push(force: true))
    await scene.reject(replacement, scene.create)
    #expect(await scene.writes.isEmpty)
}
