import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

private func a3921Diff(_ path: String) -> BNWorkspaceDiff {
    .with { state in
        state.files = [.with { $0.path = path; $0.status = .modified; $0.added = 7; $0.removed = 2 }]
    }
}

@Test func a3921_onlyAnExactCompleteUnambiguousTextChangeHasCounts() throws {
    let path = "caf\u{e9}.ts"
    let similar = "cafe\u{301}.ts"
    var diff = a3921Diff(path)
    let counts = try #require(EditorNavigationCounts(path: path, diff: diff))
    #expect(counts.added == 7 && counts.removed == 2)
    #expect(EditorNavigationCounts(path: similar, diff: diff) == nil)
    #expect(EditorNavigationCounts(path: path + ":15", diff: diff) == nil)
    diff.files[0].oldPath = similar
    #expect(EditorNavigationCounts(path: similar, diff: diff) == nil)
    diff.files.append(diff.files[0])
    #expect(EditorNavigationCounts(path: path, diff: diff) == nil)
    diff.files.removeLast()
    diff.cut = true
    #expect(EditorNavigationCounts(path: path, diff: diff) == nil)
    diff.cut = false
    diff.files[0].binary = true
    #expect(EditorNavigationCounts(path: path, diff: diff) == nil)
    diff.files[0].binary = false
    diff.files[0].clearAdded()
    #expect(EditorNavigationCounts(path: path, diff: diff) == nil)
}

@MainActor @Test func a3921_realHeaderSwitchesInPlaceAndReturnsToTheEditedPinnedTab() async throws {
    try await a2206Layout(.classic) {
        let scene = try A905Scene(theme: "graphite")
        defer { scene.finish() }
        scene.window.setContentSize(NSSize(width: 1800, height: 900))
        let review = try #require(scene.controller.review)
        let file = Fixture.reviewFile
        review.openFile("web/lib/http.ts", line: nil)
        review.openFile(file, line: nil)
        scene.root.layoutSubtreeIfNeeded()
        let editor = try #require(scene.dock.panel(DockReviewHost.filePanelID(file))?.view as? EditorView)
        let path = try #require(find(editor, EditorID.path))
        let back = try #require(find(editor, "editor.back") as? NSButton)
        let counts = try #require(find(editor, "editor.changes") as? DiffCountView)
        #expect(counts.isHidden && back.frame.minX >= path.frame.maxX)
        let keep = try #require(editor.onKeepOpen)
        keep()
        try a35Type(editor, "my draft")
        AppearanceSettings.current.layout = .notion
        scene.root.layoutSubtreeIfNeeded()
        #expect(!back.isHidden && back.isEnabled && back.frame.maxX <= path.frame.minX)
        #expect(back.accessibilityLabel() == "Go back to the previous file")
        #expect(!counts.isHidden && counts.frame.minX >= path.frame.maxX)
        #expect(counts.added == 12 && counts.removed == 3)
        #expect(counts.accessibilityLabel() == "12 lines added, 3 lines removed")
        #expect(editor.isDirty && editor.text == "my draft")
        Attachment.record(try Snapshotter.png(of: editor, size: editor.bounds.size, scale: 1), named: "a3921-notion.png")
        let stale = try #require(editor.onBack)
        review.confirmDiscard = { _ in Issue.record("A kept file must retain its draft"); return false }
        review.openFile("web/lib/http.ts", line: nil)
        scene.root.layoutSubtreeIfNeeded()
        let other = try #require(scene.dock.panel("file:web/lib/http.ts")?.view as? EditorView)
        let returnButton = try #require(find(other, "editor.back") as? NSButton)
        returnButton.performClick(nil)
        scene.root.layoutSubtreeIfNeeded()
        stale()
        #expect(review.fileInFront?.path == file && editor.isDirty && editor.text == "my draft")
        AppearanceSettings.current.layout = .classic
        scene.root.layoutSubtreeIfNeeded()
        #expect(counts.isHidden && back.frame.minX >= path.frame.maxX)
    }
}

@MainActor @Test func a3921_countsYieldBeforeThePathAndArrowInANarrowEditor() async throws {
    try await a2206Layout(.notion) {
        var model = EditorModel()
        model.document = .open(path: Fixture.reviewFile, data: Data("File".utf8), revision: "base", bytes: 4, binary: false, isText: true)
        let editor = EditorView(model: model)
        editor.onBack = {}
        editor.backEnabled = true
        editor.changeCounts = EditorNavigationCounts(path: Fixture.reviewFile, diff: a3921Diff(Fixture.reviewFile))
        let window = host(editor, size: NSSize(width: 124, height: 260))
        defer { window.close() }
        let back = try #require(find(editor, "editor.back"))
        let path = try #require(find(editor, EditorID.path))
        let close = try #require(find(editor, EditorID.close))
        let counts = try #require(find(editor, "editor.changes"))
        #expect(counts.isHidden && !back.isHidden && path.frame.width > 0)
        #expect(back.frame.maxX <= path.frame.minX && path.frame.maxX <= close.frame.minX)
        Attachment.record(try Snapshotter.png(of: editor, size: editor.bounds.size, scale: 1), named: "a3921-narrow.png")
    }
}

@MainActor @Test func a3921_disconnectAndReplacementRetireHistoryAndTogglingLayoutNeedsNoRead() async throws {
    try await a2206Layout(.notion) {
        try await withA35(answer: { request in
            switch request.body {
            case .readFile(let read): return a35File(read.path, read.path, revision: "base", withData: read.maxBytes != 0)
            case .diffWorkspace: return .diff(a3921Diff("two.txt"))
            default: return nil
            }
        }) { bench in
            let review = bench.review
            for path in ["one.txt", "two.txt"] {
                review.openFile(path, line: nil)
                try await a35Until("the requested file") { review.fileInFront?.text == path }
            }
            let editor = try #require(bench.window.view.panel("file:two.txt")?.view as? EditorView)
            let action = try #require(editor.onBack)
            try #require(review.canGoBack)
            AppearanceSettings.current.layout = .classic
            bench.layout()
            AppearanceSettings.current.layout = .notion
            bench.layout()
            review.isReady = { _ in false }
            action()
            review.follow()
            #expect(review.fileInFront?.path == "two.txt" && !review.canGoBack)
            review.isReady = { _ in true }
            review.reconnected(Fixture.workHostID)
            action()
            #expect(!review.canGoBack)
            review.openFile("three.txt", line: nil)
            try await a35Until("the next file") { review.fileInFront?.text == "three.txt" }
            try #require(review.canGoBack)
            let third = try #require(bench.window.view.panel("file:three.txt")?.view as? EditorView)
            let previous = try #require(third.onBack)
            a35ChangeWork(bench) { work in
                if let index = work.workspaces.firstIndex(where: { $0.workspaceID == a35Workspace }) {
                    work.workspaces[index].createdMs += 1
                }
            }
            previous()
            #expect(review.fileInFront?.path == "three.txt" && !review.canGoBack)
            let reads = await bench.commands { if case .readFile(let file) = $0, file.maxBytes != 0 { file.path } else { nil } }
            #expect(reads == ["one.txt", "two.txt", "three.txt"])
        }
    }
}
