import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

private let a4428Text = BNDiffEntry.with {
    $0.path = "Sources/Welcome.swift"
    $0.status = .modified
    $0.added = 1
    $0.removed = 1
}

private let a4428Binary = BNDiffEntry.with {
    $0.path = "Welcome.png"
    $0.status = .added
    $0.binary = true
}

@Test func a4428_partialListAndShorterPreviewKeepTheFullWorkspaceTotals() throws {
    var diff = BNWorkspaceDiff()
    diff.files = [a4428Text, a4428Binary]
    diff.cut = true
    diff.skipped = [.with { $0.path = "Archive.zip" }]
    diff.added = 2_304
    diff.removed = 19
    let card = try #require(PhoneChangesSummary(diff))
    #expect(card.totals?.added == 2_304 && card.totals?.removed == 19)
    #expect(card.spoken.contains("2304 added, 19 removed"))
    #expect(card.notes.contains("unlisted text files") && card.notes.contains("1 skipped and excluded from totals"))
    #expect(card.notes.contains("Binary files excluded"))
    #expect(PhoneChangesList(diff).notes.joined(separator: " · ") == card.notes)

    diff.files = (0...PhoneTheme.Steps.blockLines).map { index in
        var file = a4428Text
        file.path = "Source-\(index).swift"
        return file
    }
    let preview = try #require(PhoneChangesSummary(diff))
    #expect(preview.notes.contains("1 more listed") && preview.totals?.added == diff.added)
    #expect(!PhoneChangesList(diff).notes.contains { $0.contains("more listed") })
    diff.files[PhoneTheme.Steps.blockLines].clearAdded()
    let incomplete = try #require(PhoneChangesSummary(diff))
    #expect(incomplete.totals == nil && incomplete.notes.contains("Line totals unavailable"))
    #expect(!incomplete.notes.contains("Totals cover") && !incomplete.spoken.contains("2304 added"))
}

@Test func a4428_cutListCanOmitAllCountedTextFiles() throws {
    var diff = BNWorkspaceDiff()
    diff.files = [a4428Binary]
    diff.cut = true
    #expect(PhoneChangesList(diff).totals == nil)

    diff.added = 12
    let card = try #require(PhoneChangesSummary(diff))
    #expect(card.totals?.added == 12 && card.totals?.removed == 0)
    #expect(card.notes.contains("unlisted text files"))
    diff.added = 0
    diff.removed = 3
    #expect(PhoneChangesList(diff).totals?.removed == 3)

    diff.cut = false
    #expect(PhoneChangesList(diff).totals == nil)
    diff.cut = true
    diff.files.append(a4428Text)
    diff.files[1].clearAdded()
    #expect(PhoneChangesList(diff).totals == nil)
}

@Test func a4428_noMeasuredLinesAreDifferentFromAMeasuredZero() throws {
    var diff = BNWorkspaceDiff()
    #expect(PhoneChangesList(diff).totals == nil)
    diff.skipped = [.with { $0.path = "Assets/archive" }]
    #expect(PhoneChangesList(diff).totals == nil)
    diff.files = [a4428Binary]
    #expect(PhoneChangesList(diff).totals == nil)
    var moved = a4428Text
    moved.status = .renamed
    moved.oldPath = "Sources/Hello.swift"
    moved.added = 0
    moved.removed = 0
    diff.files.append(moved)
    let zero = try #require(PhoneChangesList(diff).totals)
    #expect(zero.added == 0 && zero.removed == 0)
    #expect(PhoneChangesSummary(diff)?.spoken.contains("0 added, 0 removed") == true)
    diff.files[1].clearRemoved()
    #expect(PhoneChangesList(diff).totals == nil)
}

#if os(macOS)
import AppKit

private actor A4428Reads {
    private(set) var lists = 0
    private(set) var files: [String] = []

    func list() -> BNWorkspaceDiff {
        lists += 1
        var diff = BNWorkspaceDiff()
        diff.files = [a4428Binary]
        if lists > 1 {
            diff.files.append(a4428Text)
            diff.added = 412
            diff.removed = 19
            diff.cut = true
            if lists > 2 { diff.files[1].clearRemoved() }
        }
        return diff
    }

    func file(_ path: String) -> BNFileDiff {
        files.append(path)
        return .with {
            $0.path = path
            $0.text = "@@ -1 +1 @@\n-old\n+new\n"
        }
    }
}

@MainActor @Test func a4428_sheetRefreshReplacesScopeAndKeepsDiffReadsExplicit() async throws {
    let reads = A4428Reads()
    let source = PhoneChangesSource(
        key: PhoneGitKey(recordID: "home", workspaceID: "demo"), machine: "Home",
        list: { await reads.list() }, file: { path, _ in await reads.file(path) })
    let sheet = PhoneChangesSheet(entry: PhoneChangesEntry(id: source.key) { source })
    let (window, view) = PhoneSnapshot.laidOutView(of: sheet.frame(width: 320), dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    func node(_ id: String) -> A3012Node? {
        view.layoutSubtreeIfNeeded()
        return a3012Nodes(view).first { $0.id == id }
    }
    func press(_ id: String) throws {
        let button = try #require(node(id))
        #expect(button.press())
    }
    await phoneEventually("binary file") { node("changes.file.0") != nil }
    #expect(node("changes.totals") == nil && node("changes.scope") != nil)
    try press("changes.refresh")
    await phoneEventually("host totals") { node("changes.totals") != nil && node("changes.file.1") != nil }
    let totals = try #require(node("changes.totals"))
    #expect(totals.object.accessibilityLabel?() == "412 added, 19 removed")
    #expect(await reads.files.isEmpty)
    try press("changes.file.1")
    await phoneEventually("chosen diff") { node("changes.diff") != nil }
    try press("changes.refresh")
    await phoneEventually("missing counts") {
        node("changes.file.1") != nil && node("changes.scope") != nil && node("changes.totals") == nil
    }
    #expect(node("changes.diff") == nil)
    #expect(await reads.files == [a4428Text.path])
    #expect(await reads.lists == 3)
}
#endif
