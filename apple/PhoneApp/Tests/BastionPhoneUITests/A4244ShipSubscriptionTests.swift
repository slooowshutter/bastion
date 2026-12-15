import Foundation
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a4244_sharedWatchesKeepTheSnapshotOnlyUntilTheNextSubscription() async throws {
    let setup = try await A710Setup.make(start: false)
    defer { Task { await setup.end() } }
    let model = setup.model
    let key = PhoneGitKey(recordID: setup.record.id, workspaceID: "ws-1")
    let current = GitStreamEvent.state(workspaceID: key.workspaceID, .with { $0.branch = "first" })
    let ended = GitStreamEvent.ended(workspaceID: key.workspaceID, code: .notFound, message: "Ended")
    model.watchGit(key)
    model.received(current, recordID: key.recordID)
    model.watchGit(key)
    #expect(model.gits[key]?.state?.branch == "first")
    model.unwatchGit(key)
    #expect(model.gitWatchers[key] == 1)
    #expect(model.gits[key]?.state?.branch == "first")
    model.unwatchGit(key)
    model.received(ended, recordID: key.recordID)
    #expect(model.gits[key]?.state?.branch == "first")
    #expect(model.gits[key]?.ended == nil)
    model.watchGit(key)
    #expect(model.gits[key] == nil)
    model.received(current, recordID: key.recordID)
    model.received(ended, recordID: key.recordID)
    #expect(model.gitWatchers[key] == nil)
    #expect(model.gits[key]?.ended == "Ended")
    #expect(model.gits[key]?.state?.branch == "first")
    model.watchGit(key)
    #expect(model.gits[key] == nil)
    model.received(.state(workspaceID: key.workspaceID, .with { $0.branch = "next" }), recordID: key.recordID)
    #expect(model.gits[key]?.state?.branch == "next")
}

@MainActor @Test func a4244_reconnectionAndReplacementNeedANewResetOnlyOnThisRecord() async throws {
    let setup = try await A710Setup.make(inFront: true)
    defer { Task { await setup.end() } }
    let model = setup.model
    let key = PhoneGitKey(recordID: setup.record.id, workspaceID: "ws-1")
    let other = PhoneGitKey(recordID: BastionID.make(), workspaceID: key.workspaceID)
    model.watchGit(other)
    model.received(.state(workspaceID: other.workspaceID, .with { $0.branch = "other" }), recordID: other.recordID)

    let stream = "git:" + key.workspaceID
    await setup.host.hold(stream)
    model.watchGit(key)
    model.watchGit(key)
    @MainActor func supplySnapshot(_ number: Int, branch: String) async throws {
        await phoneEventually("Current host awaiting this Git reset") {
            guard model.hosts.first?.state == .ready, model.hosts.first?.catchingUp == false else { return false }
            return await setup.host.subscribes.filter { $0 == stream }.count == number
        }
        #expect(model.gitWatchers[key] == 2)
        #expect(model.gits[key] == nil)
        #expect(PhoneRoot.shipValues(of: model, key)?.git == nil)
        #expect(model.gits[other]?.state?.branch == "other")
        let destination = try #require(await setup.host.subscriber(of: stream))
        var response = BNHostMessage()
        response.resumeReset.handle = destination.handle
        response.resumeReset.epoch = 1
        response.resumeReset.reason = .snapshotOnly
        response.resumeReset.git.seq = 1
        response.resumeReset.git.state.branch = branch
        await destination.wire.push(try FrameCodec.encode(response))
        await phoneEventually("New Git reset") { model.gits[key]?.state?.branch == branch }
        #expect(PhoneRoot.shipValues(of: model, key)?.git?.branch == branch)
    }

    let connection = try #require(model.connection(ofRecord: key.recordID))
    try await supplySnapshot(1, branch: "initial")
    await setup.host.dropAll()
    try await supplySnapshot(2, branch: "reconnected")
    #expect(model.connection(ofRecord: key.recordID) === connection)
    model.add(setup.record)
    #expect(model.connection(ofRecord: key.recordID) !== connection)
    #expect(model.gits[key] == nil)
    try await supplySnapshot(3, branch: "replaced")
}
