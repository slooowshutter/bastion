import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

private let a3544Rename = """
    diff --git a/old/Guide.md b/docs/Guide.md
    similarity index 100%
    rename from old/Guide.md
    rename to docs/Guide.md
    """

private let a3544Hunk = "@@ -2,1 +2,1 @@ start\n-before\n+after\n"

private let a3544Diff = BNWorkspaceDiff.with {
    $0.base = "origin/main"
    $0.files = [
        .with { $0.path = "docs/Guide.md"; $0.oldPath = "old/Guide.md"; $0.status = .renamed; $0.added = 0; $0.removed = 0 },
        .with { $0.path = "docs/Next.md"; $0.oldPath = "draft.md"; $0.status = .renamed; $0.added = 1; $0.removed = 1 },
        .with { $0.path = "gone"; $0.status = .deleted; $0.added = 0; $0.removed = 1 },
        .with { $0.path = "new"; $0.status = .added; $0.added = 1; $0.removed = 0 },
        .with { $0.path = "app.png"; $0.status = .modified; $0.binary = true },
        .with { $0.path = "index.md"; $0.status = .modified; $0.added = 1; $0.removed = 1 },
    ]
}

private func a3544Answer(_ command: BNCommand) -> BNCommandResult.OneOf_Result? {
    switch command.body {
    case .diffWorkspace: return .diff(a3544Diff)
    case .diffFile(let read):
        var result = BNFileDiff()
        result.path = read.path
        switch read.path {
        case "docs/Guide.md": result.text = a3544Rename
        case "gone": result.text = "@@ -1 +0,0 @@\n-removed\n"
        case "new": result.text = "@@ -0,0 +1 @@\n+new\n"
        case "app.png": result.text = ""
        default: result.text = a3544Hunk
        }
        return .fileDiff(result)
    case .listFiles:
        return .files(.with { $0.entries = [.with { $0.path = "app.png"; $0.kind = .file; $0.bytes = 57_000 }] })
    case .readFile(let read):
        return a35File(read.path, "first\nafter\n", revision: "r1", withData: read.maxBytes > 0)
    default: return nil
    }
}

@MainActor private func a3544View(_ bench: A35Bench) async throws -> ChangesDrawerView {
    bench.review.listPollInterval = .infinity
    try await a35Until("the original file diff") {
        guard let view = find(bench.root, ChangesID.diff)?.enclosingScrollView?.superview as? ChangesDrawerView else { return false }
        return view.model.fileNote == .moved("old/Guide.md", unchanged: true)
    }
    bench.layout()
    return try #require(find(bench.root, ChangesID.diff)?.enclosingScrollView?.superview as? ChangesDrawerView)
}

@MainActor @Test func a3544_theDiffExplainsMovesAndDeletionsWithoutChangingFileRequestsOrLineTargets() async throws {
    let saved = AppearanceSettings.current
    defer { AppearanceSettings.current = saved }
    AppearanceSettings.current = AppearanceSettings(defaults: MemoryDefaults())
    AppearanceSettings.current.layout = .classic
    try await withA35(drawer: .changes, answer: a3544Answer) { bench in
        let view = try await a3544View(bench)
        let context = try #require(find(view, "changes.context"))
        var lineActions: [ChangesDrawerAction] = []
        let forward = view.onAction
        view.onAction = { action in
            if case .openLine = action { lineActions.append(action) }
            forward?(action)
        }
        #expect(labels(context).contains("Moved from old/Guide.md, with nothing changed inside."))
        #expect(view.model.diffNote.isEmpty)
        #expect(shownText(find(view, ChangesID.file("docs/Guide.md"))).contains("from old"))
        try #require(press(view, ChangesID.file("gone")))
        try await a35Until("the removed file") { view.model.hunks.count == 1 }
        #expect(labels(context).contains("Deleted on this branch"))
        view.activateDiffRow(1)
        #expect(lineActions.isEmpty)
        try #require(press(view, ChangesID.file("index.md")))
        try await a35Until("the ordinary change") { view.model.hunks.count == 1 }
        #expect(context.isHidden)
        try #require(press(view, ChangesID.file("docs/Next.md")))
        try await a35Until("the edited move") { view.model.hunks.count == 1 }
        #expect(labels(context).contains("Moved from draft.md"))
        view.activateDiffRow(2)
        #expect(lineActions == [.openLine(path: "docs/Next.md", line: 2)])
        try await a35Until("the current path opens at the correct line") { (find(bench.root, EditorID.code) as? CodeView)?.cursorLine == 2 }
        let reads = await bench.commands { if case .readFile(let read) = $0 { read } else { nil } }
        #expect(reads.filter { $0.maxBytes > 0 }.map(\.path) == ["gone", "index.md", "docs/Next.md"])
        let requests = await bench.commands { if case .diffFile(let read) = $0 { read } else { nil } }
        #expect(requests.map(\.path) == ["docs/Guide.md", "gone", "index.md", "docs/Next.md"])
        #expect(requests.last?.oldPath == "draft.md")
    }
}

@MainActor @Test func a3544_theNotionTagsWrapAndExposeTheWholeOldNameInANarrowDrawer() throws {
    let saved = AppearanceSettings.current
    defer { AppearanceSettings.current = saved }
    AppearanceSettings.current = AppearanceSettings(defaults: MemoryDefaults())
    AppearanceSettings.current.layout = .notion
    let view = ChangesDrawerView(model: ChangesDrawerModel())
    let window = host(view, size: NSSize(width: 223, height: 386))
    defer { window.orderOut(nil) }
    let old = "Documentation/Old/long-filename-before-it-moved.md"
    var model = ChangesDrawerModel()
    model.files = a3544Diff.files.map(ChangedFile.init)
    model.hunks = UnifiedDiff.parse(a3544Hunk)
    for (path, note) in [("gone", WorkspaceDiffNote.deleted), ("new", .added), ("docs/Next.md", .moved(old, unchanged: false))] {
        model.selectedPath = path
        model.fileNote = note
        view.model = model
        view.layoutSubtreeIfNeeded()
        let context = try #require(find(view, "changes.context"))
        #expect(!context.isHidden && labels(context).contains(note.title))
        let detail = try #require(context.subviews.compactMap { $0 as? NSTextField }.first { $0.toolTip != nil })
        #expect(detail.accessibilityLabel() == note.title + " " + note.detail)
        #expect(detail.frame.maxX <= context.bounds.width && detail.frame.height > 0)
        let scroll = try #require(find(view, ChangesID.diff)?.enclosingScrollView)
        #expect(scroll.frame.minY >= context.frame.maxY && scroll.frame.height > 0)
    }
    Attachment.record(try Snapshotter.png(of: view, size: view.bounds.size), named: "a3544-move.png")
    let context = try #require(find(view, "changes.context"))
    AppearanceSettings.current.layout = .classic
    view.layoutSubtreeIfNeeded()
    #expect(labels(context) == ["Moved from \(old)"])
    AppearanceSettings.current.layout = .notion
    view.layoutSubtreeIfNeeded()
    #expect(labels(context) == ["Moved", "from \(old)"])
}

@MainActor @Test func a3544_loadingAndTruncatedMovesNeverAssertTheContentsAreIdentical() async throws {
    try await withA35(drawer: .changes, answer: a3544Answer) { bench in
        let view = try await a3544View(bench)
        await bench.host.hold { if case .diffFile = $0.body { true } else { false } }
        try #require(press(view, ChangesID.file("docs/Next.md")))
        #expect(view.model.diffNote == "Loading…")
        #expect(view.model.fileNote == .moved("draft.md", unchanged: false))
        try #require(press(view, ChangesID.file("docs/Guide.md")))
        #expect(view.model.fileNote == .moved("old/Guide.md", unchanged: false))
        await bench.host.set { command in
            guard case .diffFile(let read) = command.body else { return a3544Answer(command) }
            return .fileDiff(.with { $0.path = read.path; $0.text = a3544Rename; $0.cut = true })
        }
        await bench.host.release()
        try await a35Until("the cut note") { view.model.diffNote.hasPrefix("The diff is cut") }
        #expect(view.model.fileNote == .moved("old/Guide.md", unchanged: false))
        #expect(view.model.selectedPath == "docs/Guide.md")
        await bench.host.set { command in
            guard case .diffFile = command.body else { return a3544Answer(command) }
            return .fileDiff(.with { $0.path = "another"; $0.text = a3544Rename })
        }
        try #require(press(view, ChangesID.file("docs/Next.md")))
        try await a35Until("a mismatched answer is rejected") { view.model.diffNote.contains("another file") }
        #expect(view.model.fileNote == .moved("draft.md", unchanged: false))
    }
}

@MainActor @Test func a3544_binarySizeOnlyUsesTheCurrentListingAndMakesNoExtraHostCall() async throws {
    let plain = "A binary file. There are no lines to show."
    let sized = "A binary file, \(ArchivePlan.bytesText(57_000)). There are no lines to show."
    try await withA35(drawer: .changes, answer: a3544Answer) { bench in
        let view = try await a3544View(bench)
        try #require(press(view, ChangesID.file("app.png")))
        try await a35Until("the binary without a listing") { view.model.diffNote == plain }
        let first = await bench.commands { if case .listFiles(let request) = $0 { request } else { nil } }
        #expect(first.isEmpty)
        bench.review.loadDiff()
        bench.review.loadFiles()
        try await a35Until("a fresh byte count") { view.model.diffNote == sized }
        #expect(text(view, ChangesID.diffNote) == sized)
        bench.review.loadDiff()
        try await a35Until("the old listing has expired") { view.model.diffNote == plain }
        let lists = await bench.commands { if case .listFiles(let request) = $0 { request } else { nil } }
        #expect(lists.count == 1)
        let reads = await bench.commands { if case .readFile(let request) = $0 { request } else { nil } }
        // The dock already opens the file tab when the file row is pressed.
        #expect(reads.filter { $0.maxBytes > 0 }.map(\.path) == ["app.png"])
    }
}

@Test func a3544_onlyExplicitMetadataCountsForBinarySizesAndIdenticalMoves() {
    var file = ChangedFile(path: "é.png", oldPath: "old.png", status: .renamed, binary: true)
    var listing = FileListing()
    let noSize = "A binary file. There are no lines to show."
    let valid = FileItem(path: file.path, bytes: 57_000)
    for items in [[FileItem(path: "e\u{301}.png", bytes: 57_000)], [FileItem(path: file.path, state: .deleted, bytes: 57_000)],
                  [FileItem(path: file.path, kind: .link, bytes: 57_000)], [FileItem(path: file.path, bytes: UInt64.max)],
                  [FileItem(path: file.path)], [valid, valid]] {
        listing.items = items
        #expect(WorkspaceDiffNote.binary(file, listing: listing) == noSize)
    }
    listing.items = [valid]
    listing.cut = true
    #expect(WorkspaceDiffNote.binary(file, listing: listing) == noSize)
    #expect(WorkspaceDiffNote(file, completeText: a3544Rename) == .moved("old.png", unchanged: false))
    file.binary = false
    #expect(WorkspaceDiffNote(file, completeText: a3544Rename) == .moved("old.png", unchanged: false))
    file.added = 0
    file.removed = 0
    #expect(WorkspaceDiffNote(file, completeText: "") == .moved("old.png", unchanged: false))
    file.oldPath = ""
    #expect(WorkspaceDiffNote(file, completeText: a3544Rename) == nil)
}
