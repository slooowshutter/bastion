import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

private func a3667File(_ path: String) -> BNFileContent {
    .with {
        $0.path = path
        $0.text = true
        $0.data = Data("first\nsecond\nthird\n".utf8)
        $0.bytes = UInt64($0.data.count)
        $0.revision = "original"
    }
}

@MainActor private func a3667Menu(_ scene: A905Scene, _ panel: String) throws -> NSMenuItem {
    let group = try #require(scene.dock.groupView(try scene.groupID(holding: panel)))
    let menu = try #require(group.tabMenu(for: panel))
    #expect(menu.items.map(\.title) == ["Keep Open"])
    return try #require(menu.items.first)
}

@MainActor private func a3667Select(_ item: NSMenuItem) throws {
    let target = try #require(item.target)
    let action = try #require(item.action)
    _ = target.perform(action, with: item)
}

@MainActor @Test func a3667_keyboardAndContextMenuKeepRealEditorsAlongsideOneReplaceablePreview() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let review = try #require(scene.controller.review)
    let first = "src/index.ts"
    let second = "tests/index.ts"
    let one = DockReviewHost.filePanelID(first)
    let two = DockReviewHost.filePanelID(second)
    review.openEditor(first, content: a3667File(first))
    scene.root.layoutSubtreeIfNeeded()
    let editor = try #require(scene.dock.panel(one)?.view as? EditorView)
    let button = try #require(find(editor, "editor.keepOpen") as? NSButton)
    #expect(!button.isHidden && button.accessibilityLabel() == "Keep Open")
    #expect(scene.window.makeFirstResponder(button))
    button.keyDown(with: try #require(keyEvent(" ", code: 49)))
    #expect(scene.dock.panel(one)?.aside == "Kept")
    try a35Type(editor, "unsaved\nlocal\nthird")
    review.confirmDiscard = { _ in Issue.record("A kept file does not need to be discarded"); return false }
    review.openEditor(second, content: a3667File(second))
    scene.root.layoutSubtreeIfNeeded()
    try a3667Select(a3667Menu(scene, two))
    #expect(scene.dock.panel(two)?.aside == "Kept")
    review.openEditor("preview.txt", content: a3667File("preview.txt"))
    review.openEditor("notes.txt", content: a3667File("notes.txt"))
    scene.root.layoutSubtreeIfNeeded()
    #expect(scene.dock.panel("file:preview.txt") == nil)
    #expect(editor.window == nil && scene.dock.panel(one)?.view === editor)
    #expect(review.unsavedEditors.map(\.path) == [first])
    let active = try #require(scene.dock.groupView(try scene.groupID(holding: "file:notes.txt")))
    let clock = active.now
    active.now = { clock() + DockMetrics.revealDuration }
    active.tick()
    active.now = clock
    scene.root.layoutSubtreeIfNeeded()
    let index = try #require(active.group.tabs.firstIndex(of: "file:notes.txt"))
    #expect(active.tabFrames[index] == active.tabRects[index])
    Attachment.record(try Snapshotter.png(of: scene.root, size: scene.root.bounds.size, scale: 1), named: "a3667-tabs.png")

    let pointer = A905Pointer(window: scene.window)
    try pointer.click(at: scene.tab(two), in: scene.dock)
    #expect(review.fileInFront?.path == second)
    review.openFile(first, line: 2)
    scene.root.layoutSubtreeIfNeeded()
    #expect(editor.window === scene.window && review.fileInFront?.text == "unsaved\nlocal\nthird")
    #expect((find(editor, EditorID.code) as? CodeView)?.cursorLine == 2)
    #expect(scene.dock.panel(two)?.filePath == second)
    review.goBack()
    #expect(review.fileInFront?.path == second)
    scene.dock.change { $0.close(two) }
    #expect(scene.dock.panel(two) == nil && scene.dock.panel(one)?.view === editor)
    var asked: [String] = []
    review.confirmDiscard = { asked.append($0); return false }
    scene.dock.change { $0.close(one) }
    #expect(asked == [first] && scene.dock.model.group(holding: one)?.active == one && editor.isDirty)
    review.confirmDiscard = { _ in true }
    scene.dock.change { $0.close(one) }
    #expect(scene.dock.panel(one) == nil && review.unsavedEditors.isEmpty && scene.dock.panel("file:notes.txt") != nil)
}

@MainActor @Test func a3667_staleTargetsAndEquivalentNamesCannotReplaceOrPinTheWrongBuffer() throws {
    let scene = try A905Scene(theme: "cursor")
    defer { scene.finish() }
    let review = try #require(scene.controller.review)
    let local = try #require(review.selection())
    let path = "caf\u{E9}.ts"
    let panel = DockReviewHost.filePanelID(path)
    review.openEditor(path, content: a3667File(path))
    let original = try #require(scene.dock.panel(panel)?.view as? EditorView)
    let menu = try a3667Menu(scene, panel)
    var other = local
    other.hostID += "-remote"
    review.selection = { [other] in other }
    review.follow()
    review.render()
    review.openEditor(path, content: a3667File(path))
    try a3667Select(menu)
    #expect(scene.dock.panel(panel)?.view !== original)
    #expect(scene.dock.panel(panel)?.aside == nil)
    review.selection = { local }
    review.follow()
    review.render()
    try a3667Select(menu)
    #expect(scene.dock.panel(panel)?.view === original && scene.dock.panel(panel)?.aside == nil)
    try a3667Select(a3667Menu(scene, panel))
    var warning = ""
    review.notice = { warning = $0 }
    let equivalent = "cafe\u{301}.ts"
    review.openEditor(equivalent, content: a3667File(equivalent))
    #expect(!warning.isEmpty && review.fileInFront?.path.utf8.elementsEqual(path.utf8) == true)
    #expect(scene.dock.panel(panel)?.view === original)
    review.openEditor(".env.example", content: a3667File(".env.example"))
    let env = try #require(scene.dock.panel("file:.env.example")?.view as? EnvTab)
    #expect(env.editor.onKeepOpen == nil)
    review.openEditor("plain.txt", content: a3667File("plain.txt"))
    #expect(scene.dock.panel("file:.env.example") == nil && scene.dock.panel(panel)?.view === original)
}

@MainActor @Test func a3667_onlyTheActiveFilePollsAndSaveAllRetainsFailedText() async throws {
    try await withA35(answer: { request in
        switch request.body {
        case .readFile(let read):
            return a35File(read.path, "original", revision: "base", withData: read.maxBytes != 0)
        case .writeFile(let write) where write.path == "one.txt":
            return a35Error(.invalidArgument, "File refused")
        case .writeFile(let write):
            return a35File(write.path, "", revision: "saved", written: true, withData: false)
        default: return nil
        }
    }) { bench in
        let review = bench.review
        review.openFile("one.txt", line: nil)
        try await a35Until("the first document") { review.fileInFront?.text == "original" }
        let one = try #require(bench.window.view.panel("file:one.txt")?.view as? EditorView)
        let keep = try #require(one.onKeepOpen)
        keep()
        try a35Type(one, "local one")
        review.openFile("two.txt", line: nil)
        try await a35Until("the second document") { review.fileInFront?.text == "original" }
        let two = try #require(bench.window.view.panel("file:two.txt")?.view as? EditorView)
        try a35Type(two, "local two")
        review.pollOpenFile()
        try await a35Until("the active check") {
            await bench.commands { if case .readFile(let read) = $0, read.maxBytes == 0 { read } else { nil } }.count > 0
        }
        let checks = await bench.commands { if case .readFile(let read) = $0, read.maxBytes == 0 { read.path } else { nil } }
        #expect(checks == ["two.txt"])
        #expect(review.unsavedEditors.map(\.path) == ["two.txt", "one.txt"])
        let response = await review.saveUnsavedEditors()
        let failure = try #require(response)
        #expect(failure.path == "one.txt")
        let writes = await bench.commands { if case .writeFile(let write) = $0 { write } else { nil } }
        #expect(writes.count == 2)
        #expect(writes.allSatisfy { $0.baseRevision == "base" && $0.workspaceID == a35Workspace })
        #expect(one.isDirty && !two.isDirty && one.model.error.contains("File refused"))
        review.revealUnsaved(failure)
        #expect(review.fileInFront?.text == "local one" && one.window === bench.root.window)
    }
}

@MainActor @Test func a3667_detachedReadsAndActionsCannotAlterAReplacement() async throws {
    try await withA35(answer: { request in
        guard case .readFile(let read) = request.body else { return nil }
        return a35File(read.path, "old", revision: "r1")
    }) { bench in
        let review = bench.review
        await bench.host.hold { if case .readFile = $0.body { true } else { false } }
        review.openFile("a.txt", line: nil)
        let first = try #require(bench.window.view.panel("file:a.txt")?.view as? EditorView)
        try await a35Until("first request") {
            await bench.commands { if case .readFile(let read) = $0 { read } else { nil } }.count == 1
        }
        review.openEditor("b.txt", content: a3667File("b.txt"))
        let second = try #require(bench.window.view.panel("file:b.txt")?.view as? EditorView)
        let pin = try #require(second.onKeepOpen)
        review.openEditor("a.txt", content: a3667File("a.txt"))
        pin()
        first.onAction?(.close)
        second.onAction?(.save("stale"))
        await bench.host.release()
        let barrier = try await bench.connection.readFile(workspaceID: a35Workspace, path: "barrier.txt", maxBytes: 0)
        #expect(barrier.path == "barrier.txt")
        #expect(bench.window.view.panel("file:a.txt")?.aside == nil)
        #expect(first.model.document == nil && review.fileInFront?.path == "a.txt")
        #expect(review.fileInFront?.text == "first\nsecond\nthird\n")
        let writes = await bench.commands { if case .writeFile(let write) = $0 { write } else { nil } }
        #expect(writes.isEmpty)
    }
}

@MainActor @Test func a3667_backgroundPreviewKeepsItsDraftDuringACancelOrSelectionChange() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let review = try #require(scene.controller.review)
    let selected = try #require(review.selection())
    review.openEditor("pinned.txt", content: a3667File("pinned.txt"))
    try a3667Select(a3667Menu(scene, "file:pinned.txt"))
    review.openEditor("preview.txt", content: a3667File("preview.txt"))
    let preview = try #require(scene.dock.panel("file:preview.txt")?.view as? EditorView)
    try a35Type(preview, "draft")
    review.openFile("pinned.txt", line: nil)
    var asked: [String] = []
    review.confirmDiscard = { asked.append($0); return false }
    review.openFile("other.txt", line: nil)
    #expect(asked == ["preview.txt"] && review.fileInFront?.text == "draft")
    #expect(scene.dock.model.group(holding: "file:preview.txt")?.active == "file:preview.txt")
    review.openFile("pinned.txt", line: nil)
    var away = selected
    away.workspace.workspaceID += "-other"
    review.confirmDiscard = { [weak review, away] _ in
        review?.selection = { away }
        return true
    }
    review.openFile("other.txt", line: nil)
    #expect(scene.dock.panel("file:other.txt") == nil && scene.dock.panel("file:preview.txt")?.view === preview)
    #expect(preview.text == "draft" && review.unsavedEditors.map(\.path) == ["preview.txt"])
    review.selection = { selected }
    review.confirmDiscard = { _ in true }
    review.openFile("other.txt", line: nil)
    #expect(scene.dock.panel("file:preview.txt") == nil && scene.dock.panel("file:pinned.txt") != nil)
}

@MainActor @Test func a3667_replacementConnectionCannotAdoptARetainedDraftByPolling() async throws {
    try await withA35 { bench in
        let review = bench.review
        review.openEditor("draft.txt", content: a3667File("draft.txt"))
        let editor = try #require(bench.window.view.panel("file:draft.txt")?.view as? EditorView)
        let keep = try #require(editor.onKeepOpen)
        keep()
        try a35Type(editor, "a local change")
        try await withA35 { other in
            let replacement = other.connection
            review.connection = { _ in replacement }
            review.pollOpenFile()
            #expect(editor.model.error.contains("connection changed"))
            let failed = await review.saveUnsavedEditors()
            #expect(failed?.path == "draft.txt" && editor.isDirty && editor.text == "a local change")
            let calls = await other.commands { body -> String? in
                switch body {
                case .readFile(let read): return read.path
                case .writeFile(let write): return write.path
                default: return nil
                }
            }
            #expect(!calls.contains("draft.txt"))
        }
    }
}
