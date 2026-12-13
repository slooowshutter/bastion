import Foundation
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a3199_watchedLinesAndParsedFilesMatchOnThePairedFixture() async throws {
    let world = FixtureWorld()
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let folder = try FixtureHost.folder(in: temp.url)
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: try FixtureHost.keys(), life: FakeLife(), names: FakeName(),
        colorFor: { _ in "#4ade80" }, build: "test",
        makeDialer: { _ in NeedsYouFixture.dialer(FixtureDialer(world: world), setupFailed: false) },
        hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    let id = FixtureChanges.id
    let record = FixtureHost.recordID
    let key = PhoneGitKey(recordID: record, workspaceID: id)
    await phoneEventually("workspace changes ready") { PhoneChangesEntry.live(model, key) != nil }
    let source = try #require(PhoneChangesEntry.live(model, key)?.source())
    let list = try await source.list()
    let git = try #require(await world.git(id)?.state)
    let progress = try #require(model.hosts.first(where: { $0.id == record })?.work.progress[id])
    #expect(list.files.map(\.status) == [.modified, .added])
    #expect(list.added == git.linesAdded && list.removed == git.linesRemoved)
    #expect(progress.linesAdded == git.linesAdded && progress.linesRemoved == git.linesRemoved)
    var added = 0
    var removed = 0
    for entry in list.files {
        let diff = try await source.diff(entry)
        let lines = try #require(diff.hunks.first).lines
        #expect(lines.count(where: { $0.kind == .added }) == entry.added)
        #expect(lines.count(where: { $0.kind == .removed }) == entry.removed)
        added += Int(entry.added)
        removed += Int(entry.removed)
    }
    #expect(added == list.added && removed == list.removed)
    let missing = try await source.file("unknown.csv", "")
    #expect(missing.text.isEmpty)
    await #expect(throws: (any Error).self) { try await source.file("../overview.csv", "") }
    await #expect(throws: FixtureRefusal.self) { try await world.changes("ws-cap") }
    let review = try await world.archiveReview(id)
    _ = try await world.archive(.with { $0.workspaceID = id }, reviewed: review, now: Date())
    await #expect(throws: FixtureRefusal.self) { try await world.changes(id) }
    await model.connection(ofRecord: record)?.stop()
}
