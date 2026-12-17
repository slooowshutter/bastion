import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor private func a4566Switch(_ scene: A923Scene) throws {
    let saved = AppearanceSettings.current
    let appearance = AppearanceSettings(defaults: MemoryDefaults())
    AppearanceSettings.current = appearance
    defer { AppearanceSettings.current = saved }
    let view = scene.view
    view.applyColors()
    let list = scene.list
    let status = try #require(find(view, SearchID.status) as? NSTextField)
    let box = try #require(view.field.superview)
    var opened: [String] = []
    view.onOpen = { path, line in opened.append("\(path):\(line)") }
    list.open(row: 0)
    list.open(row: 2)
    #expect(list.opened == .line(file: 1, line: 0) && list.folded == [0])
    let original = view.model
    #expect(view.takeKeyboard())
    let editor = try #require(scene.window.firstResponder as? NSTextView)
    let selection = NSRange(location: 1, length: 2)
    editor.setSelectedRange(selection)
    for layout in [PageLayout.notion, .classic] {
        appearance.layout = layout
        scene.layout()
        let notion = layout == .notion
        #expect(box.layer?.backgroundColor == (notion ? Theme.Color.hoverWash : Theme.Color.raised).cgColor)
        #expect(view.field.font?.pointSize == (notion ? NotionMetrics.rowFont : Theme.Search.fieldTextSize))
        #expect(status.textColor == (notion ? Theme.Color.soft : Theme.Review.mute))
        #expect(status.stringValue == original.status && view.model == original)
        #expect(view.field.hasKeyboard && scene.window.firstResponder === editor)
        #expect(editor.selectedRange() == selection && editor.string == "rank")
        #expect(list.shown[1][0].marks == [NSRange(location: 3, length: 4)])
        let rows = try #require(list.accessibilityChildren() as? [NSAccessibilityElement])
        try #require(rows.count == 3)
        #expect(rows[0].accessibilityLabel() == "Expand first.swift, 1 line")
        #expect(rows[2].isAccessibilitySelected())
        #expect(list.folded == [0] && list.opened == .line(file: 1, line: 0))
        #expect(opened == ["nested/second.swift:7"])
    }
}

@MainActor @Test func a4566_switchingSearchLayoutPreservesTheLiveQueryAndKeyboard() async throws {
    let scene = try await A923Scene()
    do {
        let result = a923Results([
            a923File("first.swift", [a923Line(2, "rank", [(0, 4)])]),
            a923File("nested/second.swift", [a923Line(7, "  🏁 rank", [(7, 11)])]),
        ])
        await scene.host.set(answer: a923Answers(["rank": result]))
        scene.search.find("rank")
        try await scene.waitForFiles(result.files.map(\.path))
        try a4566Switch(scene)
        try await Task.sleep(for: .seconds(Limits.searchDebounce * 2))
        #expect(await scene.host.searches.count == 1)
    } catch {
        await scene.finish()
        throw error
    }
    await scene.finish()
}

@MainActor @Test func a4566_newSearchUsesTheChosenLayoutAndRepaintsTheSameRows() throws {
    _ = NSApplication.shared
    let saved = AppearanceSettings.current
    let appearance = AppearanceSettings(defaults: MemoryDefaults())
    appearance.layout = .notion
    AppearanceSettings.current = appearance
    defer { AppearanceSettings.current = saved }
    let view = SearchView()
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 360, height: 420),
                          styleMask: .borderless, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    defer { window.close() }
    window.contentView = view
    view.apply(SearchViewModel(files: a923CompetitionRank().files))
    view.layoutSubtreeIfNeeded()
    view.list.open(row: 1)
    let size = view.list.bounds.size
    try #require(size.width > 0 && size.height > 0)
    #expect(view.field.font?.pointSize == NotionMetrics.rowFont)
    let notion = try Snapshotter.png(of: view.list, size: size)
    appearance.layout = .classic
    let classic = try Snapshotter.png(of: view.list, size: size)
    #expect(notion != classic)
    #expect(view.list.opened == .line(file: 0, line: 0))
}
