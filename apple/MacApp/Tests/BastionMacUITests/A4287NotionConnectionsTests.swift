import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor @Test func a4287_eachVerifiedConnectionUsesOnePublicFileAndKeepsItsOtherOrigins() throws {
    let calls = DataRequests()
    let model = calls.model
    var preview = DataSample.preview
    preview.sources = [.with { $0.path = "../outside" }, DataSample.local.sources[0]]
    var unknown = DataSample.sqlite
    unknown.sources = []
    model.connections = [DataSample.local, preview, unknown, DataSample.production, DataSample.production]
    model.failures[preview.connectionID] = "Connection unavailable."
    let byFile = DataNotionGroups(model, mode: .file)
    #expect(byFile.count == 3 && byFile.omitted && byFile.files == 2)
    #expect(byFile.sections.map(\.id) == [.file(DataSample.local.sources[0].path), .file(nil)])
    #expect(byFile.sections.first?.rows.map(\.id) == [DataSample.local.connectionID, preview.connectionID])
    #expect(byFile.failures.map(\.id) == [preview.connectionID])
    let first = try #require(byFile.visible.first)
    #expect(first.connection.sources == DataSample.local.sources)
    #expect(byFile.sections.last?.id.title == "Source unavailable")
    let byKind = DataNotionGroups(model, mode: .kind)
    #expect(byKind.sections.map(\.id) == [.kind("Postgres"), .kind("SQLite")])
    model.search = "Neon"
    let filtered = DataNotionGroups(model, mode: .kind)
    #expect(filtered.count == 1 && filtered.visible.first?.connection == preview)
    #expect(filtered.revision != byKind.revision && calls.bodies.isEmpty)
    model.search = "unmatched"
    let empty = DataNotionGroups(model, mode: .file)
    #expect(empty.count == 0 && empty.files == 0 && empty.failures.isEmpty && empty.sections.isEmpty)
}

@MainActor @Test func a4287_arrowsAndReturnSkipFoldedRowsWithoutOpeningAnything() throws {
    let calls = DataRequests()
    let model = calls.model
    let preview = DataSample.preview.connectionID
    let local = DataSample.local.connectionID
    let production = DataSample.production.connectionID
    let list = DataNotionGroups(model, mode: .file, folded: [.file(DataSample.preview.sources[0].path)])
    #expect(list.target(.downArrow, from: local)?.id == production)
    #expect(list.target(.upArrow, from: production)?.id == local)
    #expect(list.target(.upArrow, from: local) == nil)
    #expect(list.target(.return, from: preview) == nil)
    #expect(list.target(.return, from: production)?.connection == DataSample.production)
    #expect(list.target(.escape, from: local) == nil)
    let allFolded = DataNotionGroups(model, mode: .kind, folded: [.kind("Postgres"), .kind("SQLite")])
    #expect(allFolded.current(local) == nil && allFolded.count == DataSample.connections.count)
    #expect(calls.bodies.isEmpty && !model.browsing)
}

@MainActor private func a4287Node(_ root: NSView, _ text: String) -> AnyObject? {
    root.layoutSubtreeIfNeeded()
    var stack: [AnyObject] = [root]
    var seen = Set<ObjectIdentifier>()
    while let node = stack.popLast() {
        guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
        if node.accessibilityIdentifier?() == text || node.accessibilityLabel?() == text { return node }
        stack += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    return nil
}

@MainActor private func a4287Marked(_ root: NSView) throws -> Bool {
    let size = root.bounds.size
    let bitmap = try #require(NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height), bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
    bitmap.size = size
    root.cacheDisplay(in: root.bounds, to: bitmap)
    let column = NotionPage<EmptyView>.column(width: size.width)
    let x = Int(((size.width - column) / 2).rounded() + column) - 1
    return (0..<bitmap.pixelsHigh).contains { close(bitmap.colorAt(x: x, y: $0), NSColor(DataLook.red)) }
}

@MainActor @Test func a4287_foldRevealAndRetryStayExplicitAcrossLayouts() async throws {
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = app.perform(set, with: NSNumber(value: before), with: key) }

    for width in [520, 1280] {
        let calls = DataRequests()
        let model = calls.model
        model.connections = DataSample.connections
        model.failures[DataSample.production.connectionID] = "The database did not respond."
        let appearance = AppearanceSettings(defaults: MemoryDefaults())
        var inspected: String?
        let link = DataConnectionLink { source, _ in inspected = source.connectionID }
        let root = NSHostingView(rootView: DataHomeView(model: model, appearance: appearance, settingsLink: link)
            .buttonStyle(.plain).background(DataLook.work))
        let window = host(root, size: NSSize(width: width, height: 900))
        defer { window.close() }

        @MainActor func press(_ id: String) async throws {
            try await a923Until(id) { a4287Node(root, id) != nil }
            try #require(a4287Node(root, id)?.accessibilityPerformPress?() == true)
        }

        #expect(!window.isVisible && !window.isKeyWindow)
        #expect(a4287Node(root, "data.groups.count") == nil)
        appearance.layout = .notion
        try await press("data.group.0")
        try await a923Until("Postgres group hidden") { a4287Node(root, "data.connection.row.0") == nil }
        #expect(a4287Node(root, "data.groups.failures") != nil)
        try await press("data.failure.2")
        try await a923Until("inline retry for the production connection") { a4287Node(root, "data.open") != nil }
        #expect(model.selected == DataSample.production && calls.bodies.isEmpty)
        #expect(try a4287Marked(root))
        try await press("data.connection.settings")
        #expect(inspected == DataSample.production.connectionID && calls.bodies.isEmpty)
        try await press("By file")
        try await a923Until("each primary source has a section") { a4287Node(root, "data.group.3") != nil }
        try await press("data.connection.row.0")
        try await a923Until("selected local connection") { model.selected == DataSample.local && a4287Node(root, "data.open") != nil }
        #expect(try !a4287Marked(root))
        model.search = "production"
        try await a923Until("the local disclosure closes when filtered") { a4287Node(root, "data.open") == nil }
        try await press("data.failure.0")
        try await press("data.open")
        try await calls.settled()
        try #require(calls.bodies.count == 1)
        guard case .readDataSchema(let read) = calls.bodies.first else {
            Issue.record("Expected only the chosen schema read")
            return
        }
        #expect(read.connectionID == DataSample.production.connectionID && !window.isVisible && !window.isKeyWindow)
    }
}
