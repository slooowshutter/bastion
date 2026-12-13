import AppKit
import BastionKit
import SwiftUI
import Testing

@testable import BastionMacUI

@MainActor @Test func a3207_allWordsMatchPublicMetadataOnThisHostOnly() {
    let first = DataRequests()
    let other = DataRequests()
    other.model.hostID = "elsewhere"
    other.model.hostName = "Other machine"
    let model = first.model
    model.hostName = "Café Studio"
    model.search = "  SUPABASE\tlocal  cafe\n17.4   DATABASE_URL  toml  127.0  "
    #expect(model.visibleConnections == [DataSample.local])
    other.model.search = model.search
    #expect(other.model.visibleConnections.isEmpty)
    model.schemas.removeAll()
    #expect(model.visibleConnections.isEmpty)
    model.search = "rÉmote NEON postgres preview .development"
    #expect(model.visibleConnections == [DataSample.preview])
    model.tag = .production
    #expect(model.visibleConnections.isEmpty)
    model.search = "Production direct_url db.fitfight"
    #expect(model.visibleConnections == [DataSample.production])
    model.tag = .unspecified
    model.kind = "SQLite"
    #expect(model.visibleConnections.isEmpty)
    model.search = "Activities data/ local"
    #expect(model.visibleConnections == [DataSample.sqlite])
    model.kind = ""
    model.search = " \n\t"
    #expect(model.visibleConnections == DataSample.connections)
    #expect(first.bodies.isEmpty && other.bodies.isEmpty)
}

@MainActor @Test func a3207_filterOmitsLoginsRawAddressesDiagnosticsAndPrivateValues() {
    let spy = DataRequests()
    let model = spy.model
    var preview = DataSample.preview
    preview.sources.append(.with { $0.path = ".env.extra"; $0.key = "invalid identifier" })
    model.connections = [preview]
    model.failures[preview.connectionID] = "diagnostic"
    for query in ["reader", "postgres://", ":5432", "diagnostic", "invalid", preview.connectionID] {
        model.search = query
        #expect(model.visibleConnections.isEmpty)
        #expect(model.emptyConnectionsMessage == "No connection matches your search.")
    }
    model.search = "extra postgres_url neon.tech"
    #expect(model.visibleConnections == [preview])
    model.connections = []
    #expect(model.emptyConnectionsMessage == "No connections found.")
    #expect(spy.bodies.isEmpty)
}

@MainActor @Test func a3207_filterKeepsSelectionDraftAlertsAndRunningRequest() async throws {
    let spy = DataRequests()
    let model = spy.model
    try await spy.openBrowser()
    let selected = model.selectedID
    model.sql = "SELECT 12"
    model.home()
    model.error = "Discovery unavailable"
    model.search = "preview"
    #expect(model.visibleConnections == [DataSample.preview])
    #expect(model.error == "Discovery unavailable" && model.selectedID == selected)
    model.search = ""
    #expect(model.selectedID == selected && spy.bodies.isEmpty)
    model.open(selected)
    try await spy.settled()
    #expect(model.sql == "SELECT 12")
    var reply: CheckedContinuation<Void, Never>?
    spy.respond = { body in
        if case .readDataRows = body { await withCheckedContinuation { reply = $0 } }
        return try DataSample.answer(body)
    }
    model.showTable(namespace: "public", name: "profiles")
    try await spy.wait { reply != nil }
    let issued = spy.bodies
    model.search = "remote"
    model.search = ""
    #expect(model.isRunning && model.selectedID == selected && model.browsing)
    reply?.resume()
    try await spy.settled()
    #expect(model.rows != nil && spy.bodies == issued)
}

@MainActor
private func a3207Press(_ label: String, in root: NSView) -> Bool {
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let app: NSObject = NSApplication.shared
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: true), with: key)
    defer { _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: before), with: key) }
    root.layoutSubtreeIfNeeded()
    var stack: [AnyObject] = [root]
    while let node = stack.popLast() {
        if node.accessibilityLabel?() == label, node.accessibilityPerformPress?() == true { return true }
        stack += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    return false
}

@MainActor @Test func a3207_filterFitsBothWidthsInLightAndDark() throws {
    let style = Theme.style
    defer { Theme.style = style }
    let base = try #require(Themes.named("graphite"))
    let light = ThemeCustom(colors: [.window: style.text, .sheet: style.text, .text: style.sheet, .soft: style.window])
    let spy = DataRequests()
    spy.model.search = "production direct"
    for (name, custom) in [("dark", ThemeCustom()), ("light", light)] {
        Theme.style = StyleTokens(ThemeLook(base, custom: custom))
        for width in [520, 1280] {
            let size = NSSize(width: width, height: 540)
            let view = NSHostingView(rootView: DataBrowserView(model: spy.model))
            let window = host(view, size: size)
            defer { window.close() }
            let png = try Snapshotter.png(of: view, size: size, scale: 1)
            Attachment.record(png, named: "a3207-\(name)-\(width).png")
            try #require(a3207Press("Clear filter", in: view))
            #expect(spy.model.search.isEmpty && spy.bodies.isEmpty)
            spy.model.search = "production direct"
        }
    }
}

@MainActor @Test func a3207_notionGlassOpensTheEditorClearAndEscapeOnlyFilter() throws {
    _ = NSApplication.shared
    let spy = DataRequests()
    let appearance = AppearanceSettings(defaults: MemoryDefaults())
    appearance.layout = .notion
    let view = NSHostingView(rootView: DataHomeView(model: spy.model, appearance: appearance))
    let window = host(view, size: NSSize(width: 520, height: 480))
    defer { window.close() }
    func settle() {
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        view.layoutSubtreeIfNeeded()
    }
    func field(_ root: NSView) -> NSTextField? {
        if let text = root as? NSTextField, text.isEditable { return text }
        for child in root.subviews {
            if let text = field(child) { return text }
        }
        return nil
    }
    settle()
    #expect(field(view) == nil)
    try #require(a3207Press("Search the connections", in: view))
    settle()
    let input = try #require(field(view))
    // The test window stays offscreen and is never the key window.
    try #require(window.makeFirstResponder(input))
    let editor = try #require(window.firstResponder as? NSTextView)
    editor.insertText("neon", replacementRange: editor.selectedRange())
    settle()
    #expect(spy.model.visibleConnections == [DataSample.preview])
    try #require(a3207Press("Clear filter", in: view))
    settle()
    #expect(spy.model.search.isEmpty)
    window.setContentSize(NSSize(width: 1280, height: 720))
    settle()
    let next = try #require(window.firstResponder as? NSTextView)
    next.insertText("no match", replacementRange: next.selectedRange())
    settle()
    #expect(spy.model.visibleConnections.isEmpty)
    window.sendEvent(try #require(keyEvent("\u{1b}", code: escapeKey)))
    settle()
    #expect(spy.model.search.isEmpty && field(view) == nil)
    #expect(a3207Press("Search the connections", in: view))
    #expect(spy.model.visibleConnections == DataSample.connections && spy.bodies.isEmpty)
}
