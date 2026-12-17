import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor @Test func a4464_countsRespectTheOtherFilterAndAllSearchWords() {
    let calls = DataRequests()
    let model = calls.model
    #expect(model.homeFilterCounts.kinds == ["Neon": 1, "SQLite": 1, "Supabase Postgres": 2])
    model.kind = "Neon"
    model.tag = .local
    #expect(model.visibleConnections.isEmpty)
    #expect(model.homeFilterCounts.kinds == ["Neon": 0, "SQLite": 1, "Supabase Postgres": 1])
    #expect(model.homeFilterCounts.tags == [.unspecified: 1, .remote: 1])
    model.search = "FITFIGHT DATABASE_URL"
    #expect(model.homeFilterCounts.kinds == ["Neon": 0, "SQLite": 0, "Supabase Postgres": 1])
    #expect(model.homeFilterCounts.tags.isEmpty)
    model.kind = ""
    #expect(model.visibleConnections == [DataSample.local])
    model.search = "no matching database"
    #expect(model.homeFilterCounts.kinds == ["Neon": 0, "SQLite": 0, "Supabase Postgres": 0])
    #expect(calls.bodies.isEmpty)
}

@MainActor @Test func a4464_repeatedIDsAreUnverifiedEvenWhenSearchHidesOneCopy() {
    let calls = DataRequests()
    let model = calls.model
    var duplicate = DataSample.sqlite
    duplicate.connectionID = DataSample.preview.connectionID
    var missing = DataSample.sqlite
    missing.connectionID = ""
    model.connections = [
        DataSample.local, DataSample.production, DataSample.preview, duplicate, missing,
        BNDataConnection.with { $0.connectionID = "unknown" }
    ]
    #expect(model.uniqueConnection(DataSample.preview.connectionID) == false)
    #expect(model.homeFilterCounts.kinds == ["Supabase Postgres": 2])
    #expect(model.homeFilterCounts.tags == [.unspecified: 2, .production: 1, .local: 1])
    model.search = "neon"
    #expect(model.homeFilterCounts.kinds == ["Supabase Postgres": 0])
    model.connections = DataSample.connections
    #expect(model.homeFilterCounts.kinds["Neon"] == 1)
    #expect(calls.bodies.isEmpty)
}

@MainActor @Test func a4464_holdsDistinguishesMissingCompleteAndTruncatedSchemas() {
    let calls = DataRequests()
    let model = calls.model
    let page = DataHomeView(model: model, appearance: AppearanceSettings(defaults: MemoryDefaults()))
    let source = DataSample.local
    #expect(page.holds(DataSample.preview).isEmpty)
    #expect(page.holds(source) == "8 tables, 2 views")
    model.schemas[source.connectionID]?.cut = true
    #expect(page.holds(source) == "Partial · 8 tables, 2 views")
    model.schemas[source.connectionID] = BNDataSchema()
    #expect(page.holds(source) == "0 tables, 0 views")
    model.schemas[source.connectionID]?.cut = true
    #expect(page.holds(source) == "Partial schema")
    model.schemas[source.connectionID] = DataSample.schema
    model.connections.append(source)
    #expect(page.holds(source).isEmpty)
    #expect(calls.bodies.isEmpty)
}

@MainActor @Test func a4464_classicAndNotionExposeLiveMenuCountsWithoutReadingData() async throws {
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = app.perform(set, with: NSNumber(value: before), with: key) }

    let calls = DataRequests()
    let model = calls.model
    let appearance = AppearanceSettings(defaults: MemoryDefaults())
    let root = NSHostingView(rootView: DataHomeView(model: model, appearance: appearance))
    let window = host(root, size: NSSize(width: 1280, height: 720))
    defer { window.close() }

    @MainActor func menuValue() -> String? {
        root.layoutSubtreeIfNeeded()
        var nodes: [AnyObject] = [root]
        var seen = Set<ObjectIdentifier>()
        while let node = nodes.popLast() {
            guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
            if node.accessibilityIdentifier?() == "data.connection.kind" {
                let read: (() -> Any?)? = node.accessibilityValue
                return read?() as? String
            }
            nodes += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return nil
    }

    try await a923Until("Classic kind count") { menuValue() == "Every kind 4" }
    model.kind = "Supabase Postgres"
    try await a923Until("selected kind count") { menuValue() == "Supabase Postgres 2" }
    appearance.layout = .notion
    model.tag = .local
    try await a923Until("Notion local count") { menuValue() == "Supabase Postgres 1" }
    model.search = "activities"
    try await a923Until("zero visible matches for this kind") { menuValue() == "Supabase Postgres 0" }
    #expect(!window.isVisible && !window.isKeyWindow && calls.bodies.isEmpty)
}
