import AppKit
import BastionKit
import SwiftUI
import Testing

@testable import BastionMacUI

@MainActor
private func a3555Menu(_ root: NSView) throws -> NSMenu {
    root.layoutSubtreeIfNeeded()
    let button = try #require(find(root, "data.connection.picker") as? NSPopUpButton)
    try #require(button.window != nil && !button.isHiddenOrHasHiddenAncestor && button.frame.height == 56)
    try #require(button.accessibilityLabel()?.contains("Switch connection") == true)
    return try #require(button.menu)
}

@MainActor
private func a3555Label(_ item: NSMenuItem) -> String {
    if #available(macOS 14.4, *) { return item.title + " " + (item.subtitle ?? "") }
    return item.title
}

@MainActor
private func a3555Click(_ text: String, on menu: NSMenu) throws {
    let index = try #require(menu.items.firstIndex { a3555Label($0).contains(text) })
    menu.performActionForItem(at: index)
}

@MainActor @Test func a3555_pickerMarksTheActiveConnectionAndSwitchesSchemaAtBothWidths() async throws {
    for width in [620, 1320] {
        let spy = DataRequests()
        let model = spy.model
        let name = "QA / západ (A) · +2"
        model.connections[1].name = name
        try await spy.openBrowser()
        let root = NSHostingView(rootView: DataBrowserView(model: model))
        let size = NSSize(width: width, height: 560)
        let window = host(root, size: size)
        defer { window.close() }
        let menu = try a3555Menu(root)
        let selected = menu.items.filter { $0.state == .on }
        try #require(selected.count == 1)
        #expect(a3555Label(selected[0]).contains("fitfight · Local · Open"))
        #expect(a3555Label(selected[0]).contains(".env.local · DATABASE_URL"))
        #expect(menu.items.contains { a3555Label($0).contains("\(name) · Remote · Not opened") })
        let production = try #require(menu.items.first { $0.title.contains("Production") })
        #expect(a3555Label(production).contains(".env.production · DIRECT_URL"))
        try a3555Click(".env.local", on: menu)
        #expect(spy.bodies.isEmpty)
        try a3555Click("Production", on: menu)
        try await spy.settled()
        let request = BNReadDataSchema.with {
            $0.workspaceID = model.workspaceID
            $0.connectionID = DataSample.production.connectionID
        }
        #expect(spy.bodies == [.readDataSchema(request)] && model.selected == DataSample.production)
        let active = try a3555Menu(root)
        #expect(active.items.contains { $0.title.contains("Production · Open") && $0.state == .on })
        #expect(active.items.contains { $0.title.contains("Local · Previously opened") && $0.state == .off })
        let picture = try Snapshotter.png(of: root, size: size, scale: 1)
        Attachment.record(picture, named: "a3555-\(width).png")
        let image = try #require(NSBitmapImageRep(data: picture))
        let edge = try #require(image.colorAt(x: 1, y: image.pixelsHigh / 2)?.usingColorSpace(.deviceRGB))
        #expect(edge.redComponent > 1.4 * edge.greenComponent)
        try a3555Click("Refresh the schema", on: active)
        try await spy.settled()
        var refresh = request
        refresh.refresh = true
        #expect(spy.bodies == [.readDataSchema(request), .readDataSchema(refresh)])
        try a3555Click("All connections", on: a3555Menu(root))
        #expect(!model.browsing && spy.bodies.count == 2)
    }
}

@MainActor @Test func a3555_failedSourcesReturnToTheFilteredHomeWithoutReopeningUntilRetry() async throws {
    let spy = DataRequests()
    let model = spy.model
    model.search = "fitfight"
    model.tag = .local
    model.kind = "Supabase Postgres"
    try await spy.openBrowser()
    model.sql = "SELECT 12"
    let failed = DataSample.production
    let reason = "The test server refused this connection."
    spy.respond = { _ in throw CommandError(code: .toolFailed, message: reason) }
    model.open(failed.connectionID)
    try await spy.settled()
    let root = NSHostingView(rootView: DataBrowserView(model: model))
    let size = NSSize(width: 1320, height: 560)
    let window = host(root, size: size)
    defer { window.close() }
    let menu = try a3555Menu(root)
    #expect(!menu.items.contains { a3555Label($0).contains(reason) })
    try a3555Click("Production · Could not open", on: menu)
    #expect(!model.browsing && model.selected == failed && model.failures[failed.connectionID] == reason)
    #expect(model.search == "fitfight" && model.kind == "Supabase Postgres" && model.tag == .unspecified)
    #expect(model.visibleConnections.contains(failed) && spy.bodies.count == 1)
    Attachment.record(try Snapshotter.png(of: root, size: size, scale: 1), named: "a3555-retry.png")
    spy.respond = { try DataSample.answer($0) }
    model.open(failed.connectionID)
    try await spy.settled()
    #expect(model.browsing && model.selected == failed && model.failures.isEmpty && model.sql.isEmpty)
    try a3555Click(".env.local", on: a3555Menu(root))
    try await spy.settled()
    #expect(model.selected == DataSample.local && model.sql == "SELECT 12" && spy.bodies.count == 3)
}

@MainActor @Test func a3555_oldMenusCannotSwitchRefreshOrLeaveAChangedWorkspace() async throws {
    let changes: [(DataModel) -> Void] = [
        { $0.hostID = "elsewhere" }, { $0.workspaceID = "other" },
        { $0.request = { try DataSample.answer($0) } },
        { $0.connections.remove(at: 1) }, { $0.connections[1].tag = .production },
        { $0.connections.append(DataSample.preview) }, { $0.connections.append(DataSample.local) },
        { $0.failures[DataSample.preview.connectionID] = "diagnostic" },
        { $0.selectedID = DataSample.production.connectionID },
    ]
    for change in changes {
        let spy = DataRequests()
        try await spy.openBrowser()
        let root = NSHostingView(rootView: DataBrowserView(model: spy.model))
        let window = host(root, size: NSSize(width: 620, height: 480))
        defer { window.close() }
        let old = try a3555Menu(root)
        change(spy.model)
        let id = spy.model.selectedID
        for action in ["Remote", "Refresh the schema", "All connections"] {
            try a3555Click(action, on: old)
        }
        try await spy.settled()
        #expect(spy.model.selectedID == id && spy.model.browsing && spy.bodies.isEmpty)
    }
}

@MainActor @Test func a3555_menuLabelsDisambiguateWithoutURLsOrPrivateMetadataAndRejectDuplicateIDs() async throws {
    let spy = DataRequests()
    let model = spy.model
    model.connections[1].name = DataSample.local.name
    model.connections[1].tag = .local
    model.connections[1].sources = DataSample.local.sources
    model.connections[1].address = DataSample.local.address
    model.connections[2].name = "postgres://localhost/example"
    model.connections[2].sources = [.with { $0.path = "name=hidden"; $0.key = "invalid identifier" }]
    model.connections.append(DataSample.sqlite)
    try await spy.openBrowser()
    let root = NSHostingView(rootView: DataBrowserView(model: model))
    let window = host(root, size: NSSize(width: 620, height: 480))
    defer { window.close() }
    let menu = try a3555Menu(root)
    let titles = menu.items.map { a3555Label($0) }.joined(separator: "\n")
    for fragment in ["postgres://", "reader", "localhost", "hidden", "invalid identifier", "127.0.0.1"] {
        #expect(!titles.contains(fragment))
    }
    #expect(titles.contains("Connection 1") && titles.contains("Connection 2"))
    let duplicates = menu.items.filter { $0.title.contains("activities.sqlite") }
    #expect(duplicates.count == 2 && duplicates.allSatisfy { !$0.isEnabled })
    try a3555Click("Connection 2", on: menu)
    try await spy.settled()
    #expect(model.selectedID == DataSample.preview.connectionID && spy.bodies.count == 1)
}

@MainActor @Test func a3555_reconnectExpiresFailuresAndDropsSchemaAnswersFromThePreviousHost() async throws {
    let spy = DataRequests()
    try await spy.openBrowser()
    let model = spy.model
    let original = model.request
    spy.respond = { _ in throw CommandError(code: .toolFailed, message: "Unavailable") }
    model.open(DataSample.preview.connectionID)
    try await spy.settled()
    model.request = original
    let root = NSHostingView(rootView: DataBrowserView(model: model))
    let window = host(root, size: NSSize(width: 620, height: 480))
    defer { window.close() }
    let menu = try a3555Menu(root)
    #expect(menu.items.contains { $0.title.contains("Local · Previously opened") && $0.state == .on })
    var pending: CheckedContinuation<Void, Never>?
    var returned = false
    spy.respond = { body in
        await withCheckedContinuation { pending = $0 }
        returned = true
        return try DataSample.answer(body)
    }
    try a3555Click("Remote · Previous attempt failed", on: menu)
    try await spy.wait { pending != nil }
    model.request = original
    pending?.resume()
    try await spy.wait { returned && !model.busy }
    #expect(model.selected == DataSample.local && model.schemas[DataSample.preview.connectionID] == nil)
    #expect(spy.bodies.count == 2 && model.browsing)
}

@MainActor @Test func a3555_switchStopsOnlyTheActiveQueryAndRestoresItsDraftWhenReturning() async throws {
    let spy = DataRequests()
    try await spy.openBrowser()
    let model = spy.model
    model.show(.console)
    model.sql = "SELECT 42"
    var pending: CheckedContinuation<Void, Never>?
    var returned = false
    spy.respond = { body in
        if case .runDataQuery = body {
            await withCheckedContinuation { pending = $0 }
            returned = true
        }
        return try DataSample.answer(body)
    }
    model.run(model.sql)
    try await spy.wait { pending != nil }
    let run = try #require(model.consoleRun?.id)
    let root = NSHostingView(rootView: DataBrowserView(model: model))
    let window = host(root, size: NSSize(width: 1320, height: 550))
    defer { window.close() }
    let menu = try a3555Menu(root)
    #expect(menu.items.contains { $0.title == "Refresh the schema" && !$0.isEnabled })
    try a3555Click(".env.local", on: menu)
    #expect(model.isRunning && spy.bodies.count == 1)
    try a3555Click("Remote", on: menu)
    try await spy.wait { !model.busy && spy.bodies.count == 3 }
    pending?.resume()
    try await spy.wait { returned }
    #expect(spy.bodies.contains(.stopDataRun(.with { $0.runID = run })))
    #expect(model.selected == DataSample.preview && model.page == .rows && model.sql.isEmpty && model.console == nil)
    try a3555Click(".env.local", on: a3555Menu(root))
    try await spy.settled()
    #expect(model.selected == DataSample.local && model.sql == "SELECT 42" && spy.bodies.count == 4)
}
