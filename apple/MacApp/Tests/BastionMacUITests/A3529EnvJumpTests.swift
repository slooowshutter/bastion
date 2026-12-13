import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor private func a3529Lit(_ page: EnvView) -> [Int] {
    page.rowViews.filter(\.isFlashing).map(\.row.line)
}

@MainActor @Test func a3529_searchDiffAndLineCommandsReachTheOrganizedRowWithoutSelectingRawText() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let review = try #require(scene.controller.review)
    let search = try #require(scene.controller.search)
    search.view.onOpen?(Fixture.envLocal, 14)
    scene.root.layoutSubtreeIfNeeded()
    let tab = try #require(find(scene.root, EnvID.tab) as? EnvTab)
    let page = tab.page
    let code = try #require(find(tab.editor, EditorID.code) as? CodeView)
    let cursor = code.cursorLine
    #expect(tab.mode == .organized && !page.isHidden && a3529Lit(page) == [14])
    #expect(page.revealed.isEmpty && !review.focusEditor())
    #expect(press(scene.root, EnvID.byHeading))
    review.send(.openLine(path: Fixture.envLocal, line: 7))
    scene.root.layoutSubtreeIfNeeded()
    #expect(page.by == .heading && a3529Lit(page) == [7])
    let upper = try #require(page.rowView(line: 7))
    let clip = try #require(upper.enclosingScrollView?.contentView)
    let upperCenter = upper.convert(upper.bounds, to: clip).midY
    #expect(abs(clip.bounds.minY - max(0, upperCenter - clip.bounds.height / 2)) <= 1)
    let palette = scene.controller.palette
    let target = try #require(page.vars.dropFirst(page.vars.count / 2).first?.line)
    palette.open(":\(target)", animated: false)
    palette.runSelected()
    scene.root.layoutSubtreeIfNeeded()
    #expect(!palette.isOpen && a3529Lit(page) == [target] && code.cursorLine == cursor)
    let row = try #require(page.rowView(line: target))
    let centered = row.convert(row.bounds, to: clip).midY
    #expect(abs(centered - clip.bounds.midY) <= 1, "Row center \(centered), visible area \(clip.bounds)")
    #expect(press(scene.root, EnvID.line("14")))
    review.openFile(Fixture.envLocal, line: 7)
    scene.root.layoutSubtreeIfNeeded()
    #expect(tab.mode == .raw && code.cursorLine == 7)
}

@MainActor @Test func a3529_onlyRealVariablesMatchAndTheFilterAndDraftFollowOnlyExplicitJumps() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let review = try #require(scene.controller.review)
    let path = "demo.env"
    var sample = ReviewSample()
    sample.files[path] = """
        # Examples
        OPTION="first
        second"
        OPTION=none
        # DISABLED=none
        """
    review.sample = sample
    review.openFile(path, line: 3)
    scene.root.layoutSubtreeIfNeeded()
    let tab = try #require(find(scene.root, EnvID.tab) as? EnvTab)
    let page = tab.page
    let first = try #require(page.rowView(line: 2))
    #expect(first.row.replacedAt == 4 && first.shown.hidden && !first.open)
    let maskOnly = (first.accessibilityValue() as? String) == first.shown.text
    #expect(maskOnly && a3529Lit(page) == [2])
    var copied = false
    page.copyValue = { _ in copied = true }
    #expect(type(scene.root, EnvID.filter, "option"))
    review.openFile(path, line: 4)
    #expect(page.query == "option" && a3529Lit(page) == [4])
    for number in [1, 0, Int.max] {
        review.openFile(path, line: number)
        #expect(page.query == "option" && a3529Lit(page).isEmpty)
    }
    review.openFile(path, line: 5)
    #expect(page.query.isEmpty && a3529Lit(page) == [5])
    #expect(press(scene.root, EnvID.add))
    #expect(type(scene.root, EnvID.draftKey, "example"))
    let draft = try #require(find(scene.root, EnvID.draft) as? EnvDraftView)
    review.openFile(path, line: 3)
    #expect(find(scene.root, EnvID.draft) === draft && draft.keyField.stringValue == "EXAMPLE")
    #expect(a3529Lit(page) == [2] && page.revealed.isEmpty && !copied && !tab.editor.isDirty)
}

@MainActor @Test func a3529_theLastJumpOwnsTheOutstandingReadAndTheTemplateDoesNotStealIt() async throws {
    try await withA35(answer: { command in
        switch command.body {
        case .readFile(let read) where read.path == Fixture.envLocal:
            return a35File(read.path, Fixture.envLocalText, revision: "r1", withData: read.maxBytes > 0)
        case .readFile(let read) where read.path == Fixture.envSample:
            return a35File(read.path, Fixture.envSampleText, revision: "t1", withData: read.maxBytes > 0)
        case .readFile: return a35Error(.notFound, "No such file")
        case .diffWorkspace: return .diff(BNWorkspaceDiff())
        case .listFiles: return .files(BNFileList())
        default: return nil
        }
    }) { bench in
        bench.review.openFile(Fixture.envLocal, line: 7)
        bench.review.openFile(Fixture.envLocal, line: 14)
        try await a35Until("file and template shown") {
            bench.layout()
            guard let tab = find(bench.root, EnvID.tab) as? EnvTab else { return false }
            return !tab.page.isHidden && !tab.page.missing.isEmpty
        }
        let tab = try #require(find(bench.root, EnvID.tab) as? EnvTab)
        #expect(a3529Lit(tab.page) == [14] && tab.page.revealed.isEmpty)
        let row = try #require(tab.page.rowView(line: 14))
        let start = row.flashStart
        bench.review.render()
        bench.layout()
        #expect(start != nil && row.flashStart == start)
        let reads: [String] = await bench.commands { body in
            if case .readFile(let read) = body, read.maxBytes > 0 { return read.path }
            return nil
        }
        #expect(reads.filter { $0 == Fixture.envLocal }.count == 1)
    }
}

@MainActor @Test func a3529_priorTemplateAndStaleRowsAreScopedToTheirOriginalEditor() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let review = try #require(scene.controller.review)
    review.openFile(Fixture.envSample, line: 7)
    review.openFile(Fixture.envLocal, line: 55)
    scene.root.layoutSubtreeIfNeeded()
    let original = try #require(find(scene.root, EnvID.tab) as? EnvTab)
    #expect(a3529Lit(original.page).isEmpty)
    let missing = try #require(original.page.missing.first { $0.line == 55 })
    #expect(press(scene.root, EnvID.line(envRowID(missing))))
    scene.root.layoutSubtreeIfNeeded()
    let template = try #require(find(scene.root, EnvID.tab) as? EnvTab)
    #expect(template.path == Fixture.envSample && a3529Lit(template.page) == [55])
    for switchHost in [true, false] {
        var next = try #require(review.selection())
        if switchHost { next.hostID += "-other" } else { next.workspace.workspaceID += "-other" }
        review.selection = { [next] in next }
        review.follow()
        review.openFile(Fixture.envLocal, line: nil)
        scene.root.layoutSubtreeIfNeeded()
        original.page.onLine?(missing)
        let current = try #require(find(scene.root, EnvID.tab) as? EnvTab)
        #expect(current !== original && current.path == Fixture.envLocal && a3529Lit(current.page).isEmpty)
    }
}

@MainActor @Test func a3529_unavailableFileJumpsCannotReappearAfterRecovery() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let review = try #require(scene.controller.review)
    review.openFile(Fixture.envLocal, line: nil)
    scene.root.layoutSubtreeIfNeeded()
    let tab = try #require(find(scene.root, EnvID.tab) as? EnvTab)
    let model = tab.editor.model
    var deleted = model
    deleted.deleted = true
    var conflicted = model
    conflicted.conflict = .init(theirs: "", revision: "other")
    for unavailable in [deleted, conflicted] {
        tab.editor.model = unavailable
        tab.jump(to: 14)
        #expect(a3529Lit(tab.page).isEmpty)
        tab.editor.model = model
        tab.needsLayout = true
        scene.root.layoutSubtreeIfNeeded()
        #expect(a3529Lit(tab.page).isEmpty && !tab.page.isHidden && tab.mode == .organized)
    }
}
