import AppKit
import BastionKit
import SwiftUI
import Testing

@testable import BastionMacUI

@MainActor
private func a3528Loaded(_ name: String, on connection: BNDataConnection = DataSample.local) async throws -> DataRequests {
    let spy = DataRequests()
    let model = spy.model
    model.open(connection.connectionID)
    try await spy.settled()
    model.showTable(namespace: model.namespace, name: name)
    try await spy.settled()
    model.show(.structure)
    try await spy.settled()
    try #require(model.structure?.object.name == name)
    spy.bodies.removeAll()
    return spy
}

@MainActor
private func a3528Reading(_ root: NSView, _ body: () throws -> Void) throws {
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let app: NSObject = NSApplication.shared
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: true), with: key)
    defer { _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: before), with: key) }
    root.layoutSubtreeIfNeeded()
    try body()
}

@MainActor
private func a3528Find(_ text: String, in root: NSView) -> AnyObject? {
    root.layoutSubtreeIfNeeded()
    var pending: [AnyObject] = [root]
    while let node = pending.popLast() {
        let value: (() -> Any?)? = node.accessibilityValue
        if node.accessibilityLabel?() == text || (value?() as? String) == text { return node }
        pending += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    return nil
}

@MainActor @Test func a3528_loadedViewsRenderAndCopyOnlyAfterAnAccessiblePress() async throws {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    for (name, width, note) in [
        ("fight_standings", 460, "This view runs its query when read and stores no rows."),
        ("weekly_leaderboard", 950, "This materialized view stores the result of its query until the next refresh."),
    ] {
        let spy = try await a3528Loaded(name)
        let original = try #require(spy.model.structure?.definition)
        let count = board.changeCount
        let page = DataStructureView(model: spy.model) { DataDefinition.copy($0, to: board) }
        let root = NSHostingView(rootView: page.background(DataLook.work))
        let size = NSSize(width: width, height: 620)
        let window = host(root, size: size)
        defer { window.close() }
        try a3528Reading(root) {
            Attachment.record(try Snapshotter.png(of: root, size: size, scale: 1), named: "a3528-\(width).png")
            #expect(board.changeCount == count)
            let explanation = try #require(a3528Find(note, in: root))
            let noteFrame = try #require(explanation.accessibilityFrame?())
            #expect(a3528Find(original, in: root) != nil)
            let button = try #require(a3528Find("Copy definition", in: root))
            let frame = try #require(button.accessibilityFrame?())
            if width == 460 { #expect(noteFrame.height > frame.height) }
            #expect(frame.width > 0 && frame.minX >= window.frame.minX && frame.maxX <= window.frame.maxX)
            try #require(button.accessibilityPerformPress?() == true)
            #expect(a3528Find("Definition copied.", in: root) != nil)
        }
        let copied = try #require(board.string(forType: .string))
        #expect(copied.utf8.elementsEqual(original.utf8))
        #expect(spy.bodies.isEmpty)
    }
}

@MainActor @Test func a3528_sqliteKeepsItsOwnCreateAndWhitespaceAndReportsARefusal() async throws {
    let spy = try await a3528Loaded("activities", on: DataSample.sqlite)
    let model = spy.model
    #expect(DataDefinition.storage(for: .table) == nil)
    #expect(DataDefinition.storage(for: .UNRECOGNIZED(123)) == nil)
    let sql = " \tCREATE VIEW \"a;b\" AS\r\nSELECT 'x''y', '🍃', 'Cafe\u{301}' -- 你好\n \t"
    let view = BNDataObject.with { $0.kind = .view; $0.name = "a;b" }
    model.object = view
    model.structure = .with { $0.object = view; $0.definition = sql }
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    var allow = true
    let page = DataStructureView(model: model) { allow && DataDefinition.copy($0, to: board) }
    let root = NSHostingView(rootView: page)
    let window = host(root, size: NSSize(width: 500, height: 480))
    defer { window.close() }
    try a3528Reading(root) {
        try #require(a3528Find("Copy definition", in: root)?.accessibilityPerformPress?() == true)
        let copied = try #require(board.string(forType: .string))
        #expect(copied.utf8.elementsEqual(sql.utf8))
        let count = board.changeCount
        allow = false
        try #require(a3528Find("Copy definition", in: root)?.accessibilityPerformPress?() == true)
        #expect(a3528Find("Couldn’t write the definition to the clipboard.", in: root) != nil)
        #expect(a3528Find("Definition copied.", in: root) == nil && board.changeCount == count)
    }
    #expect(spy.bodies.isEmpty)
}

@MainActor @Test func a3528_blankOrMissingDefinitionDoesNotOfferCopy() async throws {
    let spy = try await a3528Loaded("fight_standings")
    for blank in ["", " \t\r\n"] {
        spy.model.structure?.definition = blank
        let table = try #require(spy.model.structure)
        #expect(!DataStructureSection.visible(in: table).contains(.definition))
        let page = DataStructureView(model: spy.model) { _ in Issue.record("Unexpected write"); return false }
        let root = NSHostingView(rootView: page)
        let window = host(root, size: NSSize(width: 600, height: 440))
        defer { window.close() }
        try a3528Reading(root) {
            #expect(a3528Find("Copy definition", in: root) == nil)
            #expect(a3528Find("No definition was returned for this view.", in: root) != nil)
            spy.model.structure = nil
            #expect(a3528Find("Copy definition", in: root) == nil)
            spy.model.structure = table
        }
    }
    #expect(spy.bodies.isEmpty)
}

@MainActor @Test func a3528_oldActionsCannotCopyOtherSourcesOrByteDifferentDefinitions() async throws {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let count = board.changeCount
    let mutations: [(DataModel) -> Void] = [
        { $0.workspaceID = "elsewhere" }, { $0.hostID = "other" },
        { $0.selectedID = DataSample.production.connectionID }, { $0.page = .console },
        { $0.object = DataSample.fights }, { $0.namespace = "other" },
        { $0.connections[0].tag = .production }, { $0.structure = nil },
        { $0.structure?.definition = "SELECT 'Cafe\u{301}'" },
    ]
    for change in mutations {
        let spy = try await a3528Loaded("fight_standings")
        let model = spy.model
        model.structure?.definition = "SELECT 'Café'"
        let table = try #require(model.structure)
        let source = try #require(model.selected)
        let block = DataDefinition(model: model, table: table, source: source, revision: model.gridID) {
            DataDefinition.copy($0, to: board)
        }
        let root = NSHostingView(rootView: block)
        let window = host(root, size: NSSize(width: 420, height: 260))
        defer { window.close() }
        try a3528Reading(root) {
            let button = try #require(a3528Find("Copy definition", in: root))
            change(model)
            try #require(button.accessibilityPerformPress?() == true)
            #expect(a3528Find("This definition is no longer current.", in: root) != nil)
        }
        #expect(board.changeCount == count && spy.bodies.isEmpty)
    }
}

@MainActor @Test func a3528_chosenColorsPreserveSQLIncludingNonBMPText() throws {
    let saved = Theme.style
    defer { Theme.style = saved }
    let style = StyleModel(defaults: MemoryDefaults())
    let sql = "SELECT '🍃', 42 -- hello\n"
    for keyword in [RGB(red: 122, green: 30, blue: 70), RGB(red: 130, green: 145, blue: 240)] {
        style.setCodeColor(keyword, for: .keywords)
        Theme.style = style.tokens
        let colored = DataDefinition.highlighted(sql)
        #expect(String(colored.characters).utf8.elementsEqual(sql.utf8))
        let ranges: [(String, CodeKind)] = [("SELECT", .keyword), ("🍃", .string), ("42", .number), ("hello", .comment)]
        for (text, kind) in ranges {
            let range = try #require(colored.range(of: text))
            #expect(colored[range].foregroundColor == Color(style.tokens.code[kind]))
        }
    }
}

@MainActor @Test func a3528_productionStillDisplaysItsFrameOnStructure() async throws {
    let spy = try await a3528Loaded("fight_standings", on: DataSample.production)
    let root = NSHostingView(rootView: DataBrowserView(model: spy.model))
    let size = NSSize(width: 820, height: 560)
    let window = host(root, size: size)
    defer { window.close() }
    let bitmap = try #require(NSBitmapImageRep(data: Snapshotter.png(of: root, size: size, scale: 1)))
    let edge = try #require(bitmap.colorAt(x: 1, y: bitmap.pixelsHigh / 2)?.usingColorSpace(.deviceRGB))
    #expect(edge.redComponent > 1.4 * edge.greenComponent)
    #expect(spy.bodies.isEmpty)
}
