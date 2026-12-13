import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

private let a3548Deleted = "Deleted on this branch"
private let a3548Lines = a3548Deleted + "\nIts last lines are in Changes, in red."
private let a3548Missing = "the requested path does not exist in this workspace"
private let a3548File = BNDiffEntry.with { $0.path = "gone"; $0.status = .deleted; $0.added = 0; $0.removed = 1 }
private let a3548Hunk = BNFileDiff.with { $0.path = "gone"; $0.text = "@@ -1 +0,0 @@\n-removed\n" }

private func a3548Answer(_ command: BNCommand) -> BNCommandResult.OneOf_Result? {
    switch command.body {
    case .diffWorkspace: return .diff(.with { $0.base = "origin/main"; $0.files = [a3548File] })
    case .diffFile: return .fileDiff(a3548Hunk)
    case .readFile(let read):
        if read.path == "image.png" {
            return .file(.with { $0.path = read.path; $0.binary = true; $0.bytes = 57_000; $0.revision = "r1" })
        }
        if read.path == "empty" { return a35File(read.path, "", revision: "r1") }
        return a35Error(.notFound, a3548Missing)
    default: return nil
    }
}

@MainActor @Test func a3548_readFailureShowsOnlyVerifiedDeletedLinesAndRetryReopensTheFile() async throws {
    let saved = AppearanceSettings.current
    defer { AppearanceSettings.current = saved }
    AppearanceSettings.current = AppearanceSettings(defaults: MemoryDefaults())
    AppearanceSettings.current.layout = .notion
    try await withA35(drawer: .changes, answer: a3548Answer) { bench in
        bench.review.listPollInterval = .infinity
        try await a35Until("the deleted file in Changes") { find(bench.root, ChangesID.file("gone")) != nil }
        try #require(press(bench.root, ChangesID.file("gone")))
        let editor = try #require(find(bench.root, ReviewID.editor) as? EditorView)
        try await a35Until("the failed read and complete hunk") { text(editor, "editor.fileState") == a3548Lines }
        let notice = "The file was not read: " + a3548Missing
        #expect(text(editor, EditorID.notice) == notice)
        #expect(text(editor, EditorID.path) == "gone")
        #expect(!editor.model.deleted && !editor.isDirty && editor.model.document == nil)
        #expect(isOn(editor, EditorID.reload) && text(editor, EditorID.reload) == "Try again")
        #expect(!isOn(editor, EditorID.saveAsNew))
        let reads = await bench.commands { if case .readFile(let read) = $0 { read } else { nil } }
        #expect(reads.map(\.path) == ["gone"])

        let compact = EditorView(model: editor.model)
        let window = host(compact, size: NSSize(width: 223, height: 224))
        defer { window.orderOut(nil) }
        compact.layoutSubtreeIfNeeded()
        let message = try #require(find(compact, "editor.fileState") as? NSTextField)
        let retry = try #require(find(compact, EditorID.reload))
        let detail = try #require(find(compact, EditorID.notice) as? NSTextField)
        #expect(message.accessibilityLabel() == a3548Lines)
        #expect(message.frame.height > Theme.Review.lineHeight && compact.bounds.contains(message.frame))
        #expect(retry.frame.maxX <= compact.bounds.width && retry.frame.minX >= detail.frame.maxX)
        #expect(detail.toolTip == notice)
        Attachment.record(try Snapshotter.png(of: compact, size: compact.bounds.size), named: "a3548-deleted.png")
        AppearanceSettings.current.layout = .classic
        #expect(!isShown(editor, "editor.fileState") && text(editor, EditorID.notice) == notice)
        AppearanceSettings.current.layout = .notion
        #expect(text(editor, "editor.fileState") == a3548Lines)

        await bench.host.set { command in
            guard case .readFile(let read) = command.body else { return a3548Answer(command) }
            return a35File(read.path, "back\n", revision: "r2", withData: read.maxBytes > 0)
        }
        try #require(press(editor, EditorID.reload))
        try await a35Until("the file came back") { editor.text == "back\n" }
        #expect(!isShown(editor, "editor.fileState") && editor.model.error.isEmpty && !editor.model.deleted)
        #expect((find(editor, EditorID.code) as? CodeView)?.isEditable == true)
        let writes = await bench.commands { if case .writeFile(let write) = $0 { write } else { nil } }
        #expect(writes.isEmpty)
    }
}

@MainActor @Test func a3548_currentBinaryBytesAreNotGuessedForUnknownSizesOrAppliedToText() async throws {
    let saved = AppearanceSettings.current
    defer { AppearanceSettings.current = saved }
    AppearanceSettings.current = AppearanceSettings(defaults: MemoryDefaults())
    AppearanceSettings.current.layout = .classic
    try await withA35(answer: a3548Answer) { bench in
        bench.review.openEditor("image.png")
        let editor = try #require(find(bench.root, ReviewID.editor) as? EditorView)
        try await a35Until("the read of the binary") { editor.model.document != nil }
        let description = "A binary file, \(ArchivePlan.bytesText(57_000)). There are no lines to show."
        #expect(text(editor, "editor.fileState") == description)
        #expect(text(editor, EditorID.notice) == "Read-only: a binary file.")
        AppearanceSettings.current.layout = .notion
        #expect(text(editor, "editor.fileState") == "A binary file, \(ArchivePlan.bytesText(57_000)).\nThere are no lines to show.")
        AppearanceSettings.current.layout = .classic
        #expect(editor.text.isEmpty && !editor.isDirty && !isOn(editor, EditorID.save))
        let key = try #require(bench.review.key)
        await bench.host.hold { if case .readFile = $0.body { true } else { false } }
        bench.review.reconnected(key.hostID)
        #expect(!isShown(editor, "editor.fileState"))
        await bench.host.release()
        try await a35Until("the revision is verified again") { text(editor, "editor.fileState") == description }

        for bytes: UInt64 in [0, UInt64.max] {
            let path = "unknown-\(bytes)"
            bench.review.openEditor(path, content: .with { $0.path = path; $0.binary = true; $0.bytes = bytes })
            #expect(text(bench.root, "editor.fileState") == "A binary file. There are no lines to show.")
        }
        bench.review.openEditor("large", content: .with {
            $0.path = "large"; $0.bytes = UInt64(Limits.fileReadMaxBytes) + 1; $0.data = Data("first\n".utf8)
        })
        #expect(!isShown(bench.root, "editor.fileState"))
        #expect(bench.review.fileInFront?.text == "first\n")
        bench.review.openEditor("empty")
        let empty = try #require(find(bench.root, ReviewID.editor) as? EditorView)
        try await a35Until("the empty text") { empty.model.document != nil }
        #expect(empty.text.isEmpty && !isShown(empty, "editor.fileState"))
        #expect((find(empty, EditorID.code) as? CodeView)?.isEditable == true)
    }
}

@MainActor @Test func a3548_workspaceAndFileDiffMustBeFreshAndComplete() async throws {
    let saved = AppearanceSettings.current
    defer { AppearanceSettings.current = saved }
    AppearanceSettings.current = AppearanceSettings(defaults: MemoryDefaults())
    AppearanceSettings.current.layout = .notion
    try await withA35(drawer: .changes, answer: a3548Answer) { bench in
        bench.review.listPollInterval = .infinity
        bench.review.openEditor("gone")
        let editor = try #require(find(bench.root, ReviewID.editor) as? EditorView)
        try await a35Until("the deleted file and hunk") { text(editor, "editor.fileState") == a3548Lines }
        await bench.host.hold { if case .diffWorkspace = $0.body { true } else { false } }
        bench.review.refresh()
        #expect(!isShown(editor, "editor.fileState"))
        await bench.host.set { command in
            guard case .diffFile = command.body else { return a3548Answer(command) }
            var cut = a3548Hunk
            cut.cut = true
            return .fileDiff(cut)
        }
        await bench.host.release()
        try await a35Until("the cut file diff") { text(bench.root, ChangesID.diffNote)?.hasPrefix("The diff is cut") == true }
        #expect(text(editor, "editor.fileState") == a3548Deleted)
        await bench.host.set { command in
            guard case .diffWorkspace = command.body else { return a3548Answer(command) }
            return .diff(.with { $0.cut = true; $0.files = [a3548File] })
        }
        bench.review.refresh()
        try await a35Until("the cut workspace diff") { bench.review.diff?.cut == true }
        #expect(!isShown(editor, "editor.fileState"))
        await bench.host.set(answer: a3548Answer)
        bench.review.refresh()
        try await a35Until("both complete responses") { text(editor, "editor.fileState") == a3548Lines }
        let key = try #require(bench.review.key)
        bench.review.reconnected(key.hostID)
        #expect(!isShown(editor, "editor.fileState"))
        #expect(isOn(editor, EditorID.reload))
        try #require(press(editor, EditorID.reload))
        try await a35Until("the initial failure has been rechecked") { text(editor, "editor.fileState") == a3548Lines }
        a35ChangeWork(bench) { work in
            guard let index = work.workspaces.firstIndex(where: { $0.workspaceID == key.workspaceID }) else { return }
            work.workspaces[index].state = .moved
            work.workspaces[index].movedToHostID = "elsewhere"
        }
        #expect(!isShown(editor, "editor.fileState") && !isOn(editor, EditorID.reload))
    }
}

@MainActor @Test func a3548_aLateMissingAnswerDoesNotExplainAnotherSelectedFileOrHost() async throws {
    let saved = AppearanceSettings.current
    defer { AppearanceSettings.current = saved }
    AppearanceSettings.current = AppearanceSettings(defaults: MemoryDefaults())
    AppearanceSettings.current.layout = .notion
    try await withA35(drawer: .changes, answer: a3548Answer) { bench in
        bench.review.listPollInterval = .infinity
        try await a35Until("the current workspace diff") { bench.review.diff != nil }
        await bench.host.hold { if case .readFile(let read) = $0.body { read.path == "gone" } else { false } }
        bench.review.openEditor("gone")
        try await a35Until("the first pending read") { await bench.commands { if case .readFile(let read) = $0 { read } else { nil } }.count == 1 }
        bench.review.openEditor("other")
        await bench.host.release()
        try await a35Until("missing outside Changes") { text(bench.root, EditorID.notice)?.contains(a3548Missing) == true }
        #expect(bench.review.fileInFront?.path == "other" && !isShown(bench.root, "editor.fileState"))
        await bench.host.hold { if case .readFile = $0.body { true } else { false } }
        bench.review.openEditor("gone")
        try await a35Until("a second pending read") { await bench.commands { if case .readFile(let read) = $0 { read } else { nil } }.count == 3 }
        let key = try #require(bench.review.key)
        bench.review.reconnected(key.hostID)
        await bench.host.release()
        try await a35Until("the old host answered") { text(bench.root, EditorID.notice)?.contains(a3548Missing) == true }
        #expect(!isShown(bench.root, "editor.fileState"))
    }
}

@Test func a3548_partialOrForeignHunksDoNotProveTheDeletedLines() {
    #expect(EditorFileState.completeDeletion(a3548File, a3548Hunk))
    var file = a3548File
    file.binary = true
    #expect(!EditorFileState.completeDeletion(file, a3548Hunk))
    var hunk = a3548Hunk
    hunk.path = "other"
    #expect(!EditorFileState.completeDeletion(a3548File, hunk))
    hunk.path = "gone"
    for text in ["", "@@ -1 +0,0 @@\n", "@@ -1,2 +0,0 @@\n-first\n", "@@ -1 +1 @@\n-first\n+next\n"] {
        hunk.text = text
        #expect(!EditorFileState.completeDeletion(a3548File, hunk))
    }
}
