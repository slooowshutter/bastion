import Observation
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a4254_chatsObservesTheFirstSnapshotBeforeItsWatchHasStarted() async throws {
    let temp = try PhoneTempFolder().make()
    let folder = try FixtureHost.folder(in: temp.url)
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: try FixtureHost.keys(), life: FakeLife(), names: FakeName(),
        colorFor: { _ in "#4ade80" }, build: "test", makeDialer: { _ in FixtureDialer() },
        hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    defer { Task { await model.stop(); temp.remove() } }
    let key = PhoneGitKey(recordID: FixtureHost.recordID, workspaceID: "ws-tie")
    await phoneEventually("Current workspace") { PhoneShip.target(on: model.hosts, key) != nil }
    let changes = AsyncStream<Void>.makeStream()
    let before = withObservationTracking {
        PhoneRoot.shipEntry(of: model, key)
    } onChange: {
        changes.continuation.yield(())
    }
    let initial = try #require(before)
    #expect(model.gitWatchers[key] == nil)
    model.gits[key] = PhoneGit(state: PhoneShipSample.git(ahead: 1))
    changes.continuation.finish()
    var updates = changes.stream.makeAsyncIterator()
    let refreshed = await updates.next() != nil
    #expect(refreshed)
    #expect(PhoneRoot.shipEntry(of: model, key)?.summary == initial.summary)

    initial.watch(true)
    defer { initial.watch(false) }
    await phoneEventually("Current commits") {
        PhoneRoot.shipEntry(of: model, key)?.summary.detail == "3 commits, no pull request yet"
    }
}
