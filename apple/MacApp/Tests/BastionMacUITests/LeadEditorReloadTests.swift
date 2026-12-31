import AppKit
import Foundation
import BastionKit
import Testing

@testable import BastionMacUI

// Tests of the lead for the editor of the review (review findings 13 and
// 15): a "Reload" whose answer comes late, and the look at the revision of
// the open file on a slow host and on one that is away. The host is the
// scripted one of `A35Support.swift`; the window is the dock (card A920:
// design 15's peek, whose file was looked at too, is gone).

/// What the host answers: the reads give `disk`, the lists are empty.
private func answers(_ disk: Shared<(text: String, revision: String)>) -> @Sendable (BNCommand) -> BNCommandResult.OneOf_Result? {
    { command in
        switch command.body {
        case .readFile(let read): return a35File(read.path, disk.value.text, revision: disk.value.revision, withData: read.maxBytes > 0)
        case .writeFile(let write):
            disk.value = (String(decoding: write.data, as: UTF8.self), "r3")
            return a35File(write.path, "", revision: "r3", written: true, withData: false)
        case .listFiles: return .files(BNFileList())
        case .diffWorkspace:
            var diff = BNWorkspaceDiff()
            diff.base = "origin/main"
            return .diff(diff)
        default: return nil
        }
    }
}

/// Types at the end of the file, as the owner does: the code view sends `textChanged`.
@MainActor
private func typeAtEnd(_ editor: EditorView, _ string: String) throws {
    func search(_ view: NSView) -> NSTextView? {
        if let view = view as? NSTextView, view.string == editor.text { return view }
        for child in view.subviews {
            if let hit = search(child) { return hit }
        }
        return nil
    }
    let view = try #require(find(editor, EditorID.code).flatMap(search))
    view.insertText(string, replacementRange: NSRange(location: (view.string as NSString).length, length: 0))
}

/// The reads of the whole file, and the looks at its revision only.
private func wholeReads(_ bench: A35Bench) async -> [BNReadFile] {
    await bench.commands { if case .readFile(let read) = $0, read.maxBytes > 0 { read } else { nil } }
}

private func revisionReads(_ bench: A35Bench) async -> [BNReadFile] {
    await bench.commands { if case .readFile(let read) = $0, read.maxBytes == 0 { read } else { nil } }
}

/// The editor of notes.txt with "one\n" at revision r1, the polls slow
/// unless the test makes them fast. The owner typed "mine\n", then an
/// agent wrote the file: the editor says "Changed on disk".
@MainActor
private func changedOnDisk(_ bench: A35Bench, _ disk: Shared<(text: String, revision: String)>) async throws -> EditorView {
    bench.review.openEditor("notes.txt")
    try await a35Until("the editor has the file") { (find(bench.root, ReviewID.editor) as? EditorView)?.text == "one\n" }
    let editor = try #require(find(bench.root, ReviewID.editor) as? EditorView)
    try typeAtEnd(editor, "mine\n")
    disk.value = ("theirs\n", "r2")
    bench.review.pollOpenFile()
    try await a35Until("the editor says Changed on disk") { editor.model.diskChanged }
    bench.layout()
    #expect(isShown(bench.root, EditorID.reload))
    return editor
}

// Review finding 15: the text typed after a click on "Reload" stays when the read answers late with another file.
@MainActor @Test func lead_aLateReloadKeepsWhatTheOwnerTypedAfterTheClick() async throws {
    let disk = Shared((text: "one\n", revision: "r1"))
    try await withA35(answer: answers(disk)) { bench in
        bench.review.filePollInterval = 3600
        let editor = try await changedOnDisk(bench, disk)

        // The owner clicks Reload, and goes on typing while the read is on its way.
        await bench.host.hold { if case .readFile(let read) = $0.body { read.maxBytes > 0 } else { false } }
        #expect(press(bench.root, EditorID.reload))
        try await a35Until("the read of Reload is at the host") { await wholeReads(bench).count == 2 }
        try typeAtEnd(editor, "more\n")
        await bench.host.release()
        try await Task.sleep(for: .milliseconds(300))

        #expect(editor.text == "one\nmine\nmore\n", "the late read replaced what the owner typed after the click")
        #expect(editor.model.document?.revision == "r1")
        #expect(editor.model.diskChanged, "the editor does not say Changed on disk")
        bench.layout()
        #expect(text(bench.root, EditorID.notice) == "Changed on disk. Reload, or keep yours and save over it")

        // A Reload with nothing typed after it takes the file on disk, as before.
        #expect(press(bench.root, EditorID.reload))
        try await a35Until("the editor has the file on disk") { editor.text == "theirs\n" }
        #expect(editor.model.document?.revision == "r2" && !editor.model.diskChanged && !bench.review.editorIsDirty)
    }
}

// Review finding 15: a read that a save overtook does not put the older file back over the saved text.
@MainActor @Test func lead_aReloadThatASaveOvertookChangesNothing() async throws {
    let disk = Shared((text: "one\n", revision: "r1"))
    try await withA35(answer: answers(disk)) { bench in
        bench.review.filePollInterval = 3600
        let editor = try await changedOnDisk(bench, disk)

        // Reload, then Save before the read answers. The host read the file
        // before the write, and its answer comes after the one of the save.
        await bench.host.hold { if case .readFile(let read) = $0.body { read.maxBytes > 0 } else { false } }
        #expect(press(bench.root, EditorID.reload))
        try await a35Until("the read of Reload is at the host") { await wholeReads(bench).count == 2 }
        #expect(press(bench.root, EditorID.save))
        try await a35Until("the save is written") { editor.model.document?.revision == "r3" && !editor.model.isSaving }
        #expect(disk.value.text == "one\nmine\n")
        disk.value = ("theirs\n", "r2")
        await bench.host.release()
        try await Task.sleep(for: .milliseconds(300))

        #expect(editor.text == "one\nmine\n", "the older file came back over the saved text")
        #expect(editor.model.document?.revision == "r3")
        #expect(!bench.review.editorIsDirty)
    }
}

// Review finding 13: a slow host gets one look at the revision of each open file at a time, not one at each interval.
@MainActor @Test func lead_aSlowHostGetsOneLookAtTheOpenFileAtATime() async throws {
    let disk = Shared((text: "one\n", revision: "r1"))
    try await withA35(answer: answers(disk)) { bench in
        bench.review.filePollInterval = 0.02
        bench.review.openEditor("notes.txt")
        try await a35Until("the editor has its file") { (find(bench.root, ReviewID.editor) as? EditorView)?.text == "one\n" }
        try await a35Until("the polls run") { await revisionReads(bench).count >= 2 }

        // The host stops answering the looks at the revision.
        await bench.host.hold { if case .readFile(let read) = $0.body { read.maxBytes == 0 } else { false } }
        let before = await revisionReads(bench).count
        try await Task.sleep(for: .milliseconds(500))
        let waiting = Array(await revisionReads(bench).dropFirst(before))
        #expect(waiting.filter { $0.path == "notes.txt" }.count <= 1, "\(waiting.count) looks wait at the host for the editor")

        // Once the host answers, the polls go on.
        await bench.host.release()
        let after = await revisionReads(bench).count
        try await a35Until("the polls go on") { await revisionReads(bench).count > after + 2 }
    }
}

// Review finding 13: no look at the open file while the host is away; one when it is back, with the new text.
@MainActor @Test func lead_noLookAtTheOpenFileWhileTheHostIsAwayAndOneWhenItIsBack() async throws {
    let disk = Shared((text: "one\n", revision: "r1"))
    try await withA35(answer: answers(disk)) { bench in
        bench.review.filePollInterval = 0.02
        bench.review.openEditor("notes.txt")
        try await a35Until("the editor has the file") { (find(bench.root, ReviewID.editor) as? EditorView)?.text == "one\n" }
        let editor = try #require(find(bench.root, ReviewID.editor) as? EditorView)

        // One look waits at the host. There is one at a time, so no other is
        // on its way when the host goes away: on a busy Mac it landed late.
        await bench.host.hold { if case .readFile(let read) = $0.body { read.maxBytes == 0 } else { false } }
        try await a35Until("a look waits at the host") { await bench.host.heldCount == 1 }

        // The connection is down: a command would wait for it and go out again at the reconnect.
        bench.review.isReady = { _ in false }
        await bench.host.release()
        let away = await revisionReads(bench).count
        try await Task.sleep(for: .milliseconds(500))
        #expect(await revisionReads(bench).count == away, "the app asked a host that is away")

        // The file changed meanwhile. The host is back: one look, then the new text.
        bench.review.filePollInterval = 3600
        try await Task.sleep(for: .milliseconds(100))
        disk.value = ("theirs\n", "r2")
        bench.review.isReady = { _ in true }
        let back = await revisionReads(bench).count
        bench.review.reconnected(Fixture.workHostID)
        try await a35Until("the editor has the new text") { editor.text == "theirs\n" }
        #expect(await revisionReads(bench).count == back + 1)
    }
}
