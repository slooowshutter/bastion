import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor
private func a4588Node(_ root: NSView, _ id: String, _ name: String = "") -> AnyObject? {
    root.layoutSubtreeIfNeeded()
    var stack: [AnyObject] = [root]
    var seen = Set<ObjectIdentifier>()
    while let item = stack.popLast() {
        guard seen.insert(ObjectIdentifier(item)).inserted else { continue }
        if item.accessibilityIdentifier?() == "data.table.\(id)",
           name.isEmpty || item.accessibilityLabel?()?.contains(name) == true { return item }
        stack += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    return nil
}

@MainActor
private func a4588Filter(_ view: NSView) -> NSTextField? {
    if let field = view as? NSTextField, field.isEditable { return field }
    for child in view.subviews {
        if let field = a4588Filter(child) { return field }
    }
    return nil
}

@MainActor
private func a4588Read(_ name: String) -> BNCommand.OneOf_Body {
    .readDataStructure(.with {
        $0.workspaceID = "space"
        $0.connectionID = DataSample.local.connectionID
        $0.namespace = "public"
        $0.name = name
    })
}

@MainActor @Test func a4588_structurePicksAndReturnReadOnlyTheSelectedMetadataAndBackRestoresIt() async throws {
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = app.perform(set, with: NSNumber(value: before), with: key) }

    for compact in [false, true] {
        let spy = DataRequests()
        try await spy.openBrowser()
        let model = spy.model
        model.sql = "SELECT 1"
        model.showStructure(namespace: "public", name: "profiles", part: .keys, revision: model.structureID)
        try await spy.settled()
        let size = NSSize(width: compact ? 480 : 1320, height: 720)
        let root = NSHostingView(rootView: DataBrowserView(model: model).frame(width: size.width, height: size.height))
        let owner = host(root, size: size)
        defer { owner.close() }
        try await spy.wait { a4588Node(root, "search") != nil }
        var presented = true
        let panel = DataBrowserPopover(model: model, presented: Binding(get: { presented }, set: { presented = $0 }),
                                       panel: .tables(.constant(false)))
        // Mount the actual compact picker without displaying a system popover.
        let picker: NSView = compact ? NSHostingView(rootView: panel) : root
        let narrow = compact ? host(picker, size: NSSize(width: DataLook.sidebar, height: 440)) : nil
        defer { narrow?.close() }
        try await spy.wait { a4588Node(picker, "open", "fights") != nil }
        try #require(a4588Node(picker, "open", "fights")?.accessibilityPerformPress?() == true)
        try await spy.wait { !model.busy && model.currentStructure?.object.name == "fights" }
        #expect(!compact || !presented)
        #expect(model.page == .structure && model.structureTarget?.part == .columns)
        #expect(spy.bodies == [a4588Read("profiles"), a4588Read("fights")])
        try await spy.wait { a4588Node(root, "back") != nil }
        try #require(a4588Node(root, "back")?.accessibilityPerformPress?() == true)
        try await spy.wait { !model.busy && model.currentStructure?.object == DataSample.profiles }
        #expect(model.page == .structure && model.previousTable == nil)
        presented = true
        if !compact { try #require(a4588Node(root, "search")?.accessibilityPerformPress?() == true) }
        let input = try #require(a4588Filter(picker))
        let window = narrow ?? owner
        try #require(window.makeFirstResponder(input))
        let editor = try #require(window.firstResponder as? NSTextView)
        if #available(macOS 15, *) { editor.writingToolsBehavior = .none }
        let old = try #require(a4588Node(picker, "open", "fights"))
        editor.insertText("STANDINGS", replacementRange: editor.selectedRange())
        try await spy.wait { a4588Node(picker, "open", "fight_standings") != nil && a4588Node(picker, "open", "fights") == nil }
        _ = old.accessibilityPerformPress?()
        #expect(!model.busy && spy.bodies.count == 3 && presented)
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        try await spy.wait { !model.busy && model.currentStructure?.object.name == "fight_standings" }
        #expect(model.page == .structure && model.structureTarget?.part == .columns)
        #expect(model.rows == nil && model.sql == "SELECT 1" && (!compact || !presented))
        let expected = ["profiles", "fights", "profiles", "fight_standings"].map { a4588Read($0) }
        #expect(spy.bodies == expected)
    }
}

@MainActor @Test func a4588_dismissedAndReplacedStructureChoicesCannotReadAndRowsStillReadsRows() async throws {
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = app.perform(set, with: NSNumber(value: before), with: key) }

    for change in ["dismiss", "host", "round trip", "replacement", "rows"] {
        let spy = DataRequests()
        try await spy.openBrowser()
        let model = spy.model
        if change != "rows" {
            model.showStructure(namespace: "public", name: "profiles", part: .indexes, revision: model.structureID)
            try await spy.settled()
        }
        var presented = true
        let panel = DataBrowserPopover(model: model, presented: Binding(get: { presented }, set: { presented = $0 }),
                                       panel: .tables(.constant(false)))
        let picker = NSHostingView(rootView: panel)
        let owner = host(picker, size: NSSize(width: DataLook.sidebar, height: 440))
        defer { owner.close() }
        try await spy.wait { a4588Node(picker, "open", "fights") != nil }
        let retained = try #require(a4588Node(picker, "open", "fights"))
        switch change {
        case "dismiss": presented = false
        case "host": model.hostID = "another"
        case "round trip": model.show(.console); model.show(.structure)
        case "replacement": model.schemas[model.selectedID] = DataSample.schema
        default:
            try #require(retained.accessibilityPerformPress?() == true)
            try await spy.wait { !model.busy && spy.reads.count == 1 }
            #expect(model.page == .rows && spy.reads.first?.name == "fights" && !presented)
            continue
        }
        _ = retained.accessibilityPerformPress?()
        #expect(!model.busy && spy.bodies == [a4588Read("profiles")])
    }
}
