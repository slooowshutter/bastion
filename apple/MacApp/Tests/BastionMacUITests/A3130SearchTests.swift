import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

@MainActor @Test func a3130_clearCancelsDebounceAndAnOutstandingReplyWithoutLosingFocus() async throws {
    let scene = try await A923Scene()
    do {
        let button = try #require(find(scene.view, SearchID.clear) as? NSButton)
        #expect(button.isHidden)
        #expect(button.accessibilityLabel() == "Clear search")
        await scene.host.set(answer: a923Answers(["rank": a923CompetitionRank()]))
        try scene.type("rank")
        scene.layout()
        #expect(!button.isHidden && button.frame.minX >= scene.view.field.frame.maxX)
        let editor = try #require(scene.window.firstResponder as? NSTextView)
        editor.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        scene.layout()
        #expect(scene.view.query.isEmpty && editor.string.isEmpty)
        #expect(scene.fieldHasKeyboard && button.isHidden)
        #expect(!scene.view.control(scene.view.field, textView: editor, doCommandBy: #selector(NSResponder.cancelOperation(_:))))
        try await Task.sleep(for: .seconds(Limits.searchDebounce * 2))
        #expect(await scene.host.searches.isEmpty)

        await scene.host.hold { if case .searchFiles? = $0.body { true } else { false } }
        scene.search.find("rank")
        try await a923Until("a search is waiting") { await scene.host.searches.count == 1 }
        button.performClick(nil)
        await scene.host.release()
        try await Task.sleep(for: .seconds(Limits.searchDebounce))
        #expect(scene.fieldHasKeyboard && button.isHidden)
        #expect(scene.search.results == nil && scene.view.query.isEmpty)
        #expect(scene.list.rows.isEmpty && scene.search.error.isEmpty)
        #expect(scene.view.model.status == "Type two letters or more.")
        try scene.type("rank")
        try await scene.waitForFiles(a923CompetitionRank().files.map(\.path))
        #expect(!button.isHidden)
    } catch {
        await scene.finish()
        throw error
    }
    await scene.finish()
}

@MainActor @Test func a3130_fileHeadingsFoldAndSelectionFollowsTheLine() async throws {
    let scene = try await A923Scene()
    do {
        var result = a923CompetitionRank()
        result.lineCount += 8
        result.complete = false
        await scene.host.set(answer: a923Answers(["rank": result]))
        scene.search.find("rank")
        try await scene.waitForFiles(result.files.map(\.path))
        let list = scene.list
        var opened: [String] = []
        scene.view.onOpen = { path, line in opened.append("\(path):\(line)") }
        let pointer = A905Pointer(window: scene.window)
        let first = try #require(list.rows.first)
        let header = CGPoint(x: list.bounds.midX, y: first.y + first.height / 2)
        let firstPath = result.files[0].path
        let lastPath = result.files[1].path
        let heading = try #require(list.accessibilityChildren()?.first as? NSAccessibilityElement)
        #expect(heading.accessibilityLabel() == "Collapse \(firstPath), 3 lines")
        let oldFrame = list.bounds.height
        try pointer.click(at: try #require(list.point(of: lastPath, line: 21)), in: list)
        #expect(list.opened == .line(file: 1, line: 1))
        try pointer.click(at: header, in: list)
        #expect(list.folded == [0] && list.bounds.height == oldFrame - Theme.Search.lineHeight * 3)
        #expect(list.rows.map(\.row) == [.file(0), .file(1), .line(file: 1, line: 0), .line(file: 1, line: 1), .note])
        #expect(list.point(of: firstPath, line: 3) == nil)
        #expect(list.opened == .line(file: 1, line: 1) && list.more == 8)
        #expect(!heading.accessibilityPerformPress(), "An obsolete accessibility row must not trigger a new one")
        let children = try #require(list.accessibilityChildren() as? [NSAccessibilityElement])
        #expect(children[0].accessibilityLabel() == "Expand \(firstPath), 3 lines")
        #expect(children[3].isAccessibilitySelected())
        #expect(children[0].accessibilityPerformPress())
        #expect(list.folded.isEmpty && list.point(of: firstPath, line: 3) != nil)
        let firstLine = try #require(list.accessibilityChildren()?[1] as? NSAccessibilityElement)
        #expect(firstLine.accessibilityPerformPress())
        #expect(opened == ["\(lastPath):21", "\(firstPath):3"])
        #expect(list.opened == .line(file: 0, line: 0))
        scene.search.find("")
        #expect(list.rows.isEmpty && list.opened == nil && list.folded.isEmpty)
    } catch {
        await scene.finish()
        throw error
    }
    await scene.finish()
}

@MainActor @Test func a3130_clearAffectsOnlyThisWorkspaceAndIdenticalFilesResetForAnotherResult() throws {
    let dock = try FixtureDock.chat()
    let search = dock.dock.search
    search.sample = { ["deep/long-name.txt": "rank rank\nrank"] }
    dock.dock.bringTabForward(SearchController.panelID)
    search.find("rank")
    let list = search.view.list
    list.open(row: 1)
    list.open(row: 0)
    #expect(list.folded == [0] && list.opened == .line(file: 0, line: 0))
    let first = search.model.files
    dock.work.railClick("ws-ide-rebuild")
    dock.root.layoutSubtreeIfNeeded()
    #expect(search.view.query.isEmpty && list.rows.isEmpty)
    search.find("rank")
    #expect(search.model.files == first)
    #expect(list.folded.isEmpty && list.opened == nil)
    let button = try #require(find(search.view, SearchID.clear) as? NSButton)
    button.performClick(nil)
    #expect(search.view.query.isEmpty)
    dock.work.railClick(Fixture.chatWorkspaceID)
    dock.root.layoutSubtreeIfNeeded()
    #expect(search.view.query == "rank" && search.model.files == first && !button.isHidden)
}

@MainActor @Test func a3130_narrowPanelsKeepTheClearButtonAndCountAvailable() throws {
    let view = SearchView()
    view.apply(SearchViewModel(files: [
        a923File("Sources/Shared/VeryLongFileName.swift", [a923Line(41, "rank rank", [(0, 4), (5, 9)])])
    ]))
    view.setQuery("rank")
    let clear = try #require(find(view, SearchID.clear))
    for width: CGFloat in [118, 212, 360] {
        view.frame = NSRect(x: 0, y: 0, width: width, height: 320)
        view.layoutSubtreeIfNeeded()
        #expect(view.field.frame.width > 0 && view.field.frame.maxX <= clear.frame.minX)
        #expect(clear.frame.maxX <= (clear.superview?.bounds.width ?? 0))
        let file = try #require(view.list.accessibilityChildren()?.first as? NSAccessibilityElement)
        #expect(file.accessibilityLabel() == "Collapse Sources/Shared/VeryLongFileName.swift, 1 line")
        let image = try #require(view.list.bitmapImageRepForCachingDisplay(in: view.list.bounds))
        view.list.cacheDisplay(in: view.list.bounds, to: image)
        #expect(image.pixelsWide > 0)
    }
}
