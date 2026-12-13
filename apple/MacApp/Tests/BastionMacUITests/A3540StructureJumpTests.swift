import AppKit
import BastionKit
import SwiftUI
import Testing

@testable import BastionMacUI

@MainActor
private func a3540Choose(_ name: String, _ part: DataStructureSection, in window: NSWindow) throws {
    let root = try #require(window.contentView)
    root.layoutSubtreeIfNeeded()
    let buttons = findAll(root, prefix: "data.structure.menu").compactMap { $0 as? NSPopUpButton }
    let button = try #require(buttons.first { $0.accessibilityLabel() == "Structure sections for public.\(name)" })
    try #require(!button.isHiddenOrHasHiddenAncestor && button.frame.width > 0)
    let menu = try #require(button.menu)
    let index = try #require(menu.items.firstIndex { $0.title == part.rawValue })
    menu.performActionForItem(at: index)
}

@MainActor
private func a3540Read<T>(_ window: NSWindow, _ body: ([AnyObject]) -> T) -> T {
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let app: NSObject = NSApplication.shared
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: true), with: key)
    defer { _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: before), with: key) }
    window.contentView?.layoutSubtreeIfNeeded()
    var pending: [AnyObject] = window.contentView.map { [$0] } ?? []
    var nodes: [AnyObject] = []
    while let node = pending.popLast() {
        nodes.append(node)
        pending += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    return body(nodes)
}

@MainActor
private func a3540Current(_ part: DataStructureSection, in window: NSWindow, spy: DataRequests) async throws {
    try await spy.wait {
        a3540Read(window) { nodes in
            guard nodes.contains(where: { $0.accessibilityLabel?() == "Parts of the table" }),
                  let choice = nodes.first(where: { $0.accessibilityIdentifier?() == "data.structure.part.\(part.rawValue)" }),
                  let heading = nodes.first(where: { $0.accessibilityIdentifier?() == "data.structure.heading.\(part.rawValue)" }),
                  let frame = heading.accessibilityFrame?() else { return false }
            return choice.isAccessibilitySelected?() == true && frame.intersects(window.frame) && (part == .columns || frame.midY >= window.frame.midY)
        }
    }
}

@MainActor @Test func a3540_tableMenusOpenTheRequestedSectionAtBothWidthsWithNoRows() async throws {
    for (width, part) in [(620, DataStructureSection.size), (1340, .indexes)] {
        let spy = DataRequests()
        try await spy.openBrowser()
        let model = spy.model
        let root = NSHostingView(rootView: DataBrowserView(model: model))
        let size = NSSize(width: width, height: 580)
        let window = host(root, size: size)
        defer { window.close() }
        try a3540Choose("fights", part, in: window)
        try await spy.settled()
        let read = BNReadDataStructure.with {
            $0.workspaceID = model.workspaceID
            $0.connectionID = model.selectedID
            $0.namespace = "public"
            $0.name = "fights"
        }
        try #require(spy.bodies == [.readDataStructure(read)])
        #expect(model.page == .structure && model.rows == nil && model.structureTarget?.part == part)
        try await a3540Current(part, in: window, spy: spy)
        Attachment.record(try Snapshotter.png(of: root, size: size, scale: 1), named: "a3540-\(width).png")
        #expect(spy.bodies.count == 1)
    }
}

@MainActor @Test func a3540_emptyAndRepeatedTargetsRemainVisibleAndManualScrollingUpdatesTheOutline() async throws {
    let spy = DataRequests()
    try await spy.openBrowser()
    let model = spy.model
    let root = NSHostingView(rootView: DataBrowserView(model: model))
    let window = host(root, size: NSSize(width: 1320, height: 560))
    defer { window.close() }
    try a3540Choose("fights", .definition, in: window)
    try await spy.settled()
    let details = try #require(model.structure)
    #expect(DataStructureSection.definition.count(details) == 0)
    #expect(!DataStructureSection.visible(in: details).contains(.definition))
    try await a3540Current(.definition, in: window, spy: spy)
    let first = try #require(model.structureTarget)
    @MainActor func document(_ view: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView, scroll.bounds.width > DataLook.sidebar,
           let content = scroll.documentView, content.bounds.height > scroll.bounds.height { return scroll }
        for child in view.subviews {
            if let scroll = document(child) { return scroll }
        }
        return nil
    }
    let scroll = try #require(document(root))
    scroll.contentView.scroll(to: .zero)
    scroll.reflectScrolledClipView(scroll.contentView)
    try await a3540Current(.columns, in: window, spy: spy)
    try a3540Choose("fights", .definition, in: window)
    try await a3540Current(.definition, in: window, spy: spy)
    #expect(first.id != model.structureTarget?.id)
    let pressed = a3540Read(window) { nodes in
        nodes.first { $0.accessibilityIdentifier?() == "data.structure.part.Keys" }?.accessibilityPerformPress?()
    }
    try #require(pressed == true)
    try await a3540Current(.keys, in: window, spy: spy)
    #expect(spy.bodies.count == 1)
}

@MainActor @Test func a3540_missingAndStaleTableChoicesDoNothingAndRowsStillOpenExplicitly() async throws {
    let spy = DataRequests()
    try await spy.openBrowser()
    let model = spy.model
    let before = model.structureID
    model.showStructure(namespace: "public", name: "missing", part: .columns, revision: before)
    #expect(model.error?.contains("Refresh the schema") == true && model.object == nil && spy.bodies.isEmpty)
    model.connections[0].tag = .production
    model.showStructure(namespace: "public", name: "fights", part: .policies, revision: before)
    #expect(spy.bodies.isEmpty && model.structureTarget == nil)
    model.showStructure(namespace: "public", name: "fights", part: .keys, revision: model.structureID)
    try await spy.settled()
    let key = try #require(model.structure?.keysOut.first)
    model.showTable(namespace: key.toNamespace, name: key.toName)
    try await spy.settled()
    #expect(model.structureTarget == nil && model.page == .rows)
    #expect(spy.reads.map(\.name) == [key.toName])
}

@MainActor @Test func a3540_wrongTableAndOldSourceRepliesCannotPublishATarget() async throws {
    let changes: [(DataModel) -> Void] = [
        { $0.hostID = "another" }, { $0.workspaceID = "other" },
        { $0.selectedID = DataSample.production.connectionID }, { $0.namespace = "elsewhere" },
        { $0.connections[0].tag = .production }, { $0.schemas.removeAll() },
        { $0.show(.console) }, { $0.object = DataSample.profiles },
    ]
    for change in changes {
        let spy = DataRequests()
        let model = spy.model
        try await spy.openBrowser()
        var delayed: CheckedContinuation<Void, Never>?
        var returned = false
        spy.respond = { body in
            await withCheckedContinuation { delayed = $0 }
            returned = true
            return try DataSample.answer(body)
        }
        model.showStructure(namespace: "public", name: "fights", part: .checks, revision: model.structureID)
        try await spy.wait { delayed != nil }
        change(model)
        delayed?.resume()
        try await spy.wait { returned && !model.busy }
        #expect(model.structureTarget == nil && model.structure == nil && spy.reads.isEmpty)
    }
    let spy = DataRequests()
    try await spy.openBrowser()
    spy.respond = { _ in .dataStructure(DataSample.fightStructure) }
    spy.model.showStructure(namespace: "public", name: "profiles", part: .keys, revision: spy.model.structureID)
    try await spy.settled()
    #expect(spy.model.error != nil && spy.model.structure == nil && spy.model.structureTarget == nil)
}

@MainActor @Test func a3540_latestTableWinsAndAnOlderResponseCannotRepositionIt() async throws {
    let spy = DataRequests()
    let model = spy.model
    try await spy.openBrowser()
    var delayed: CheckedContinuation<Void, Never>?
    var returned = false
    spy.respond = { body in
        if case .readDataStructure(let read) = body, read.name == "fights" {
            await withCheckedContinuation { delayed = $0 }
            returned = true
        }
        return try DataSample.answer(body)
    }
    model.showStructure(namespace: "public", name: "fights", part: .checks, revision: model.structureID)
    try await spy.wait { delayed != nil }
    model.showStructure(namespace: "public", name: "profiles", part: .columns, revision: model.structureID)
    try await spy.settled()
    let current = try #require(model.structureTarget)
    delayed?.resume()
    try await spy.wait { returned }
    #expect(current.part == .columns && model.structureTarget == current)
    #expect(model.structure?.object.name == "profiles" && spy.reads.isEmpty)
}
