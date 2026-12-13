import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@Test func a3583_moveRequiresBothCountsAndARealOldPathAndNeverReplacesBinary() {
    var file = BNDiffEntry.with {
        $0.path = "Sources/Cat.swift"
        $0.status = .renamed
        $0.oldPath = "Sources/Kitten.swift"
        $0.added = 0
    }
    #expect(file.phoneChangeTag == "Renamed" && !file.phoneMoveOnly)
    file.removed = 0
    #expect(file.phoneChangeTag == "Moved")
    let path = PhoneChangesSummary.Row(file)
    #expect(path.folder == "Sources/" && path.name == "Cat.swift")
    #expect(path.spoken.contains(file.oldPath))
    file.binary = true
    #expect(!file.phoneMoveOnly && PhoneChangesSummary.Row(file).detail == "Binary")
    file.binary = false
    file.added = 2
    #expect(file.phoneChangeTag == "Renamed")
    file.added = 0
    file.oldPath = ""
    #expect(!file.phoneMoveOnly)
    file.status = .deleted
    #expect(file.phoneChangeTag == "Deleted")
    file.status = .modified
    #expect(file.phoneChangeTag == "Modified")
}

@Test func a3583_headingsUseLiteralFunctionNamesOrRealLineNumbersIncludingRemovalOnly() throws {
    let hunks = try PhoneFileChanges.parse("""
    @@ -8 +9 @@ func sample() { // @@
     unchanged
    @@ -10,0 +12,2 @@
    +new
    +more
    @@ -15,2 +14,0 @@
    -first
    -second
    @@ -0,0 +0,0 @@
    """)
    #expect(hunks.map(\.phoneHeading) == ["func sample() { // @@", "From line 12", "From line 15", nil])
    let changes = PhoneFileChanges(hunks: hunks, cut: false)
    #expect(changes.rows.count == 9)
    #expect(changes.columns == 2)
    #expect(hunks.first?.header == "@@ -8 +9 @@ func sample() { // @@")
}

@MainActor @Test func a3583_plainSyntaxPreservesUnicodeAndDoesNotInterpretLinksOrMarkdown() {
    let code = #"let label = "👩‍💻 **two** é https://example.invalid" // 42"#
    let styled = PhoneDiffLines.styled(code, language: CodeLanguage.of(path: "Source.swift"))
    #expect(String(styled.characters).utf8.elementsEqual(code.utf8))
    #expect(styled.runs.contains { $0.foregroundColor == PhoneTheme.Color.merged })
    #expect(styled.runs.contains { $0.foregroundColor == PhoneTheme.Color.add })
    #expect(styled.runs.allSatisfy { $0.link == nil })
    #expect(PhoneDiffLines.styled(code, language: nil) == AttributedString(code))
}

@Test func a3583_oneLargeHunkStillHasIndependentLinePositions() throws {
    let count = 10_000
    let body = "@@ -0,0 +1,\(count) @@\n" + String(repeating: "+let number = 1\n", count: count)
    let changes = PhoneFileChanges(hunks: try PhoneFileChanges.parse(body), cut: false)
    #expect(changes.rows.count == count + 1)
    guard case .line(let hunk, let line) = changes.rows.last else {
        Issue.record("The last line has no scroll position")
        return
    }
    let last = changes.hunks[hunk].lines[line]
    #expect(last.newLine == count && last.oldLine == nil)
}

#if os(macOS)
import AppKit

private actor A3583Files {
    private(set) var paths: [String] = []
    private(set) var lists = 0
    private var waiting: CheckedContinuation<BNFileDiff, Never>?

    func list() -> BNWorkspaceDiff {
        lists += 1
        return .with {
            $0.files = [
                .with { $0.path = "one.swift"; $0.status = .deleted; $0.added = 0; $0.removed = 1 },
                .with { $0.path = "two.swift"; $0.status = .modified; $0.added = 1; $0.removed = 1 },
            ]
            $0.skipped = [.with { $0.path = "data/archive"; $0.bytes = 90_000_000 }]
        }
    }

    func file(_ path: String) async -> BNFileDiff {
        paths.append(path)
        if path == "one.swift" {
            return await withCheckedContinuation { waiting = $0 }
        }
        return .with {
            $0.path = path
            $0.text = "@@ -8,2 +9,2 @@ func current()\n original\n-before\n+after\n"
        }
    }

    func completeFirst() {
        waiting?.resume(returning: .with {
            $0.path = "one.swift"
            $0.text = "@@ -2 +1,0 @@ func previous()\n-old\n"
        })
        waiting = nil
    }
}

@MainActor @Test func a3583_switchingBeforeAReplyShowsOnlyTheNewFileAndCollapseNeedsNoRequest() async throws {
    let files = A3583Files()
    defer { Task { await files.completeFirst() } }
    let source = PhoneChangesSource(
        key: PhoneGitKey(recordID: "mac", workspaceID: "workspace"), machine: "Mac",
        list: { await files.list() }, file: { path, _ in await files.file(path) })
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
    await phoneEventually("file list") { node("changes.file.1") != nil }
    #expect(node("changes.files") != nil)
    #expect(node("changes.skipped.0") != nil)
    #expect(await files.paths.isEmpty)
    try press("changes.file.0")
    await phoneEventually("first request began") { await files.paths == ["one.swift"] }
    try press("changes.file.1")
    await phoneEventually("the second file is visible") { node("changes.line.0.0") != nil }
    #expect(node("changes.diff") != nil)
    await files.completeFirst()
    await phoneEventually("both original line numbers are spoken") {
        let spoken = node("changes.line.0.0")?.object.accessibilityLabel?() ?? ""
        return spoken.contains("Old line 8") && spoken.contains("New line 9") && spoken.contains("original")
    }
    try press("changes.file.1")
    await phoneEventually("collapsed") { node("changes.diff") == nil }
    try press("changes.refresh")
    await phoneEventually("refreshed") { await files.lists == 2 }
    #expect(await files.paths == ["one.swift", "two.swift"])
}
#endif
