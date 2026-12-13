import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a3567_theWorkspaceAndItsBranchMustRemainCurrentForBothReads() async throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let folder = try FixtureHost.folder(in: temp.url)
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: try FixtureHost.keys(), life: FakeLife(), names: FakeName(),
        colorFor: { _ in "#4ade80" }, build: "test", makeDialer: { _ in FixtureDialer() },
        hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    let key = PhoneGitKey(recordID: FixtureHost.recordID, workspaceID: FixtureChanges.id)
    await phoneEventually("workspace ready") { PhoneChangesEntry.available(key, on: model.hosts) }
    #expect(PhoneShipChanges.entry(model, key) == nil && model.gitWatchers.isEmpty)
    model.watchGit(key)
    await phoneEventually("watched workspace counts") { model.gits[key]?.state?.hasLinesAdded == true }
    let entry = try #require(PhoneShipChanges.entry(model, key))
    let source = try #require(entry.source())
    let list = try await source.list()
    #expect(list == FixtureChanges.summary)
    let added = try #require(list.files.first(where: { $0.status == .added }))
    let file = try await source.diff(added)
    #expect(!file.hunks.isEmpty)
    #expect(PhoneShipChanges.entry(model, .init(recordID: "other", workspaceID: key.workspaceID)) == nil)
    #expect(PhoneShipChanges.entry(model, .init(recordID: key.recordID, workspaceID: "other")) == nil)
    #expect(model.gitWatchers == [key: 1] && model.chat == nil)
    let watched = try #require(model.gits[key])
    model.gits[key]?.state?.fetchedMs += 1
    #expect(entry.source() != nil)
    model.gits[key]?.state?.branch = "different"
    #expect(entry.source() == nil && PhoneShipChanges.entry(model, key) == nil)
    await #expect(throws: PhoneCreateError.self) { _ = try await source.list() }
    await #expect(throws: PhoneCreateError.self) { _ = try await source.diff(added) }
    model.gits[key] = watched
    model.gits[key]?.state?.linesAdded += 1
    #expect(entry.source() == nil)
    model.gits[key] = watched
    model.gits[key]?.ended = "Branch unavailable"
    #expect(entry.source() == nil)
    model.gits[key] = watched
    model.modelListsConnection[key.recordID, default: 0] += 1
    #expect(entry.source() == nil)
    model.unwatchGit(key)
    #expect(PhoneShipChanges.entry(model, key) == nil && model.gitWatchers.isEmpty)
    await model.stop()
}

#if os(macOS)
import AppKit

private actor A3567Reads {
    var lists = 0
    var files = 0
    func list() throws -> BNWorkspaceDiff {
        lists += 1
        if lists == 1 { throw PhoneCreateError(message: "The workspace is unavailable.") }
        return FixtureChanges.summary
    }

    func file(_ path: String, _ old: String) throws -> BNFileDiff {
        files += 1
        return try FixtureChanges.file(.with { $0.path = path; $0.oldPath = old })
    }
}

@MainActor @Test func a3567_narrowShipSpeaksCountsWithoutLoadingFilesAndRetryOnlyReadsTheList() async throws {
    let key = PhoneGitKey(recordID: FixtureHost.recordID, workspaceID: FixtureChanges.id)
    let reads = A3567Reads()
    let source = PhoneChangesSource(
        key: key, machine: "Home", list: { try await reads.list() },
        file: { try await reads.file($0, $1) })
    let entry = PhoneChangesEntry(id: key) { source }
    var values = PhoneShipSample.values(of: key.workspaceID)
    var git = PhoneShipSample.git(of: key.workspaceID)
    git.branch = values.workspace.branch
    git.linesAdded = UInt32(FixtureChanges.summary.added)
    git.linesRemoved = UInt32(FixtureChanges.summary.removed)
    values.git = git
    let details = PhoneShipSample.details(of: key.workspaceID, now: PhoneShipSample.now)
    for available in [true, false] {
        let sheet = PhoneShipSheet(values: values, details: details, changes: available ? entry : nil)
        let (window, view) = PhoneSnapshot.laidOutView(
            of: sheet.frame(width: PhoneTheme.Drawer.width), dynamicTypeSize: PhoneTheme.largestTextSize)
        defer { window.orderOut(nil) }
        let row = try #require(a3012Nodes(view).first { $0.id == "ship.changes" })
        #expect(row.object.accessibilityLabel?() == "Changes, 412 added, 18 removed")
        #expect(row.object.isAccessibilityEnabled?() == available)
    }
    #expect(await reads.lists == 0)
    #expect(await reads.files == 0)
    let sheet = PhoneChangesSheet(entry: entry, title: "Workspace changes")
    let (window, view) = PhoneSnapshot.laidOutView(
        of: sheet.frame(width: PhoneTheme.Drawer.width), dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    func node(_ id: String) -> A3012Node? {
        view.layoutSubtreeIfNeeded()
        return a3012Nodes(view).first { $0.id == id }
    }
    await phoneEventually("read failure") { node("changes.retry") != nil }
    let retry = try #require(node("changes.retry"))
    #expect(retry.press())
    await phoneEventually("file list after retry") { node("changes.file.0") != nil }
    #expect(await reads.lists == 2)
    #expect(await reads.files == 0)
    #expect(node("changes.diff") == nil)
}
#endif
