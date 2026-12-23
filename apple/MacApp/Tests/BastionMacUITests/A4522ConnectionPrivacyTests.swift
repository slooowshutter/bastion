import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor @Test func a4522_onlyTheCurrentDiscoveryAndVisitCanReportASpecificFailure() {
    let calls = DataRequests()
    let model = calls.model
    let source = DataSample.local
    model.connections = [source, DataSample.preview]
    let id = source.connectionID
    var page = DataConnectionSettings(model: model, visit: UUID(), discovery: model.discoveryID,
                                      initialID: id, allowed: { true })
    let reason = "The database did not respond."
    model.error = "privateDriver diagnostics"
    #expect(DataConnectionSettings.notice(in: model)?.contains("privateDriver") == false)
    model.error = reason
    #expect(DataConnectionSettings.notice(in: model) == reason)
    model.failures[id] = reason
    #expect(DataConnectionSettings.notice(in: model) == nil)
    #expect(page.currentFailure(source) == reason)
    #expect(page.currentFailure(DataSample.preview) == nil)
    var replacement = source
    replacement.address = DataSample.preview.address
    #expect(page.currentFailure(replacement) == nil)
    page.allowed = { false }
    #expect(page.currentFailure(source) == nil)
    page.allowed = { true }
    model.failures[id] = "Could not connect to \(source.address): no answer within \(Int(Limits.dataConnectTimeout)) seconds."
    #expect(page.currentFailure(source) == "Connection attempt timed out.")
    model.connections = [source, replacement]
    page.discovery = model.discoveryID
    #expect(page.currentFailure(source) == nil)
    #expect(DataConnectionSettings.failure(source, in: model) == nil)
    model.connections = [source]
    #expect(page.currentFailure(source) == nil)
    page.discovery = model.discoveryID
    model.hostID = "another"
    #expect(page.currentFailure(source) == nil && calls.bodies.isEmpty)
}

@MainActor private func a4522Nodes(_ root: NSView) -> [AnyObject] {
    root.layoutSubtreeIfNeeded()
    var nodes: [AnyObject] = []
    var stack: [AnyObject] = [root]
    var seen = Set<ObjectIdentifier>()
    while let next = stack.popLast() {
        guard seen.insert(ObjectIdentifier(next)).inserted else { continue }
        nodes.append(next)
        stack += ((next.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    return nodes
}

@MainActor @Test func a4522_homeDetailsAndReadOnlySettingsHidePrivateFieldsAndFollowRecovery() async throws {
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = app.perform(set, with: NSNumber(value: before), with: key) }

    let calls = DataRequests()
    let model = calls.model
    var source = DataSample.local
    source.address = "postgres://privateUser@127.0.0.1:54322/privateStore"
    source.sources.insert(.with { $0.path = "/Users/privateFolder/file" }, at: 0)
    source.sources.append(.with { $0.path = ".env"; $0.key = "key=privateValue" })
    model.connections = [source]
    let id = source.connectionID
    model.schemas[id] = .with { $0.server = "server=privateServer" }
    calls.respond = { _ in throw CommandError(code: .toolFailed, message: "privateDriver diagnostics") }
    for _ in 0..<2 {
        model.open(id)
        try await calls.settled()
    }
    try #require(model.repeatedFailureID == id)
    let appearance = AppearanceSettings(defaults: MemoryDefaults())
    let home = NSHostingView(rootView: DataHomeView(model: model, appearance: appearance))
    let size = NSSize(width: 1470, height: 900)
    let homeWindow = host(home, size: size)
    defer { homeWindow.close() }
    @MainActor func node(_ root: NSView, _ id: String) -> AnyObject? {
        a4522Nodes(root).first { $0.accessibilityIdentifier?() == id }
    }
    @MainActor func verify(_ root: NSView) {
        let text = a4522Nodes(root).flatMap { item -> [String] in
            let read: (() -> Any?)? = item.accessibilityValue
            let value = read?()
            return [item.accessibilityLabel?(), item.accessibilityValueDescription?(), value as? String,
                    (value as? NSAttributedString)?.string].compactMap { $0 }
        }.joined(separator: "\n")
        for hidden in ["privateUser", "privateStore", "privateFolder", "privateServer", "privateValue", "privateDriver"] {
            #expect(!text.contains(hidden))
        }
        #expect(text.contains("postgres://••••@127.0.0.1:54322"))
        #expect(text.contains(".env.local · DATABASE_URL"))
    }
    for layout in [PageLayout.classic, .notion] {
        appearance.layout = layout
        if layout == .notion {
            try await a923Until("Notion failure action") { node(home, "data.failure.0") != nil }
            try #require(node(home, "data.failure.0")?.accessibilityPerformPress?() == true)
        }
        try await a923Until("Shared failure details") { node(home, "data.connection.failure") != nil }
        #expect(node(home, "data.connection.repeated") != nil)
        verify(home)
    }
    let page = DataConnectionSettings(model: model, visit: UUID(), discovery: model.discoveryID,
                                      initialID: id, allowed: { true })
    let settings = NSHostingView(rootView: page)
    let settingsWindow = host(settings, size: size)
    defer { settingsWindow.close() }
    try await a923Until("Settings shows the same failure") { node(settings, "data.settings.failure") != nil }
    #expect(node(settings, "data.settings.repeated") != nil && node(settings, "data.open") == nil)
    verify(settings)
    #expect(calls.bodies.count == 2 && !model.browsing)
    calls.respond = { try DataSample.answer($0) }
    model.open(id)
    #expect(page.currentFailure(source) == nil)
    try await calls.settled()
    try await a923Until("No old failure in Settings") {
        node(settings, "data.settings.name") != nil && node(settings, "data.settings.failure") == nil
    }
    #expect(node(settings, "data.settings.repeated") == nil)
    #expect(calls.bodies.count == 3 && model.browsing && model.failures.isEmpty)
}
