import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@Test func a4653_unicodeMatchesUseDisplayedCharactersAndCrossSectionBoundaries() throws {
    let pad = String(repeating: "x", count: Limits.dataCellMaxBytes - 2)
    let first = "E\u{301}🎿"
    let value = pad + "A" + first + "\naÉ🎿"
    let left = RedisStringPreview.section(value, at: 0)
    let right = RedisStringPreview.section(value, at: 1)
    #expect(left == pad + "A")
    #expect(right.hasPrefix(first) && (left + right).utf8.elementsEqual(value.utf8))
    var find = DataPreviewFind("aé🎿", in: value)
    try #require(find.status == "1 of 2")
    let hit = try #require(find.current)
    #expect(String(value[hit]).utf8.elementsEqual(("A" + first).utf8))
    let shown = value[RedisStringPreview.sectionRange(value, at: 0, revealing: hit)]
    #expect(shown.hasPrefix("A" + first) && shown.utf8.count <= Limits.dataCellMaxBytes)
    #expect(find.section(in: value) == 0)
    find.step(backward: true)
    #expect(find.section(in: value) == 1 && find.status == "2 of 2")
    find.step(backward: false)
    #expect(find.current == hit)
    #expect(DataPreviewFind("é", in: value).section(in: value) == 1)
    #expect(DataPreviewFind("👋", in: "👋🏾").hits.isEmpty)
    let expanded = "İ 🎿 Test"
    let after = try #require(DataPreviewFind("test", in: expanded).current)
    #expect(expanded[after] == "Test")
}

@Test func a4653_stopsAtLimitEvenOnOverlappingTextAndNeverInventsTotals() throws {
    let cap = Limits.dataPreviewMatchesMax
    let text = String(repeating: "aa", count: cap + 1)
    var find = DataPreviewFind("Aa", in: text)
    try #require(find.hits.count == cap)
    #expect(find.status.contains("Count stopped at \(cap.formatted())"))
    find.step(backward: true)
    #expect(find.index == cap - 1)
    let last = try #require(find.current)
    #expect(text[last.upperBound...] == "aa")
    var absent = DataPreviewFind("b", in: text)
    absent.step(backward: false)
    #expect(absent.status == "Not found" && absent.current == nil)
    #expect(DataPreviewFind("", in: text).status.isEmpty)
}

@Test func a4653_formattedAndPartialValuesSearchOnlyTheirEscapedRepresentation() throws {
    let count = Limits.dataSchemaObjectsMax
    let raw = String(repeating: "[", count: count) + #"{"n":1.2300e+009,"n":"\u0061"}"# + String(repeating: "]", count: count)
    let json = try #require(RedisStringPreview(bytes: Data(raw.utf8)).json)
    #expect(DataPreviewFind(#""N": "#, in: json).hits.count == 2)
    #expect(DataPreviewFind("1.2300E+009", in: json).hits.count == 1)
    #expect(DataPreviewFind(#"\u0061"#, in: json).hits.count == 1)
    let partial = RedisStringPreview(bytes: Data("a\tb\u{202e}".utf8), cut: true)
    let shown = RedisStringPreview.escaped(try #require(partial.text), key: false)
    #expect(partial.json == nil && partial.size.contains("Partial"))
    #expect(DataPreviewFind("\t", in: shown).hits.isEmpty)
    #expect(DataPreviewFind(#"\tb\u{202E}"#, in: shown).hits.count == 1)
}

@MainActor private func a4653Node(_ root: NSView, _ id: String) -> AnyObject? {
    root.layoutSubtreeIfNeeded()
    var pending: [AnyObject] = [root]
    var seen = Set<ObjectIdentifier>()
    while let item = pending.popLast() {
        guard seen.insert(ObjectIdentifier(item)).inserted else { continue }
        if item.accessibilityIdentifier?() == id { return item }
        pending += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    return nil
}

@MainActor private func a4653Mode(_ view: NSView) -> NSPopUpButton? {
    if let button = view as? NSPopUpButton, button.itemTitles.contains("Hex") { return button }
    for child in view.subviews {
        if let mode = a4653Mode(child) { return mode }
    }
    return nil
}

@MainActor @Test func a4653_scopesKeyboardAndRetiresControlsWhenFormatOrKeyChanges() async throws {
    let fixture = A3997Fixture(kind: "string")
    try await fixture.visit { model, _ in
        let app: NSObject = NSApplication.shared
        let setting = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        let previous = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: setting)?.takeUnretainedValue() as? Bool ?? false
        let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
        _ = app.perform(set, with: NSNumber(value: true), with: setting)
        defer { _ = app.perform(set, with: NSNumber(value: previous), with: setting) }

        let before = await fixture.wire.commands.count
        let now = Date()
        var key = try #require(model.detail)
        key.value = Data("one\ntwo".utf8)
        key.cut = true
        let view = NSHostingView(rootView: RedisKeyDetail(key: key, readAt: now, browser: model))
        let window = host(view, size: NSSize(width: 298, height: 640))
        defer { window.close() }
        @MainActor func node(_ suffix: String) -> AnyObject? { a4653Node(view, "data.redis." + suffix) }
        @MainActor func canvas() -> DataPreviewCanvas? { find(view, "data.redis.content") as? DataPreviewCanvas }
        try await a923Until("local text controls") { node("find") != nil && canvas() != nil }
        let old = try #require(canvas())
        #expect(old.starts == [0, 4] && old.firstLine == 1)
        #expect(node("font") != nil && node("query") == nil)
        let command = try #require(keyEvent("f", .command))
        let wrap = try #require(keyEvent("z", .option))
        try #require(window.makeFirstResponder(nil))
        #expect(!old.performKeyEquivalent(with: command) && !old.performKeyEquivalent(with: wrap))
        try #require(window.makeFirstResponder(old))
        #expect(old.performKeyEquivalent(with: wrap))
        try await a923Until("no wrapping") { !old.wrap }
        #expect(old.performKeyEquivalent(with: command))
        try await a923Until("local Find") { node("query") != nil }
        let menu = try #require(a4653Mode(view)?.menu)
        let hex = try #require(menu.items.firstIndex { $0.title == "Hex" })
        menu.performActionForItem(at: hex)
        try await a923Until("Hex retires text controls") { node("hex.0") != nil && node("query") == nil && canvas() == nil }
        #expect(!old.performKeyEquivalent(with: command))
        key.request.key = Data("another".utf8)
        view.rootView = RedisKeyDetail(key: key, readAt: now, browser: model)
        try await a923Until("same value on a different key") { node("find") != nil && canvas()?.wrap == true }
        try #require(node("find")?.accessibilityPerformPress?() == true)
        try await a923Until("Find reopens on demand") { node("query") != nil }
        key.request.key = Data("binary".utf8)
        key.value = Data([0xff, 0x00])
        view.rootView = RedisKeyDetail(key: key, readAt: now, browser: model)
        try await a923Until("binary only") { node("hex.0") != nil && node("query") == nil && node("find") == nil }
        #expect(await fixture.wire.commands.count == before)
        #expect(!window.isVisible)
    }
}

@MainActor @Test func a4653_sameJSONOnDifferentRowsDoesNotRetainTheOldPreview() async throws {
    let spy = DataRequests()
    try await spy.opened()
    let model = spy.model
    var rows = try #require(model.rows)
    let col = try #require(rows.columns.firstIndex { $0.name == "preferences" })
    rows.rows[1].cells[col] = rows.rows[0].cells[col]
    model.rows = rows
    model.selectCell(row: 0, column: col)
    spy.bodies.removeAll()
    let view = NSHostingView(rootView: DataCellInspector(model: model))
    let window = host(view, size: NSSize(width: 300, height: 680))
    defer { window.close() }
    func canvas() -> DataPreviewCanvas? {
        view.layoutSubtreeIfNeeded()
        return find(view, "data.cell.json.content") as? DataPreviewCanvas
    }
    try await spy.wait { canvas() != nil }
    let old = try #require(canvas())
    let command = try #require(keyEvent("f", .command))
    try #require(window.makeFirstResponder(old))
    try #require(old.performKeyEquivalent(with: command))
    model.selectCell(row: 1, column: col)
    try await spy.wait { canvas() != nil && canvas() !== old && old.open == nil }
    #expect(!old.performKeyEquivalent(with: command))
    model.selectCell(row: 1, column: 0)
    try await spy.wait { canvas() == nil }
    #expect(spy.bodies.isEmpty && model.rows == rows)
}
