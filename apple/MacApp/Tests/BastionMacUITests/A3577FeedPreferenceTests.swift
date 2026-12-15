import AppKit
import SwiftUI
import Testing

@testable import BastionMacUI

@MainActor @Test func a3577_theSixStableChoicesAreTheOnlyStoredValueAcrossLaunches() throws {
    let owner = try Fixture.dockWindow(style: StyleModel(defaults: MemoryDefaults()))
    defer { owner.close() }
    let suite = "a3577-\(UUID().uuidString)"
    let store = try #require(UserDefaults(suiteName: suite))
    defer { store.removePersistentDomain(forName: suite) }
    let key = "workspace-feed.variant"
    let panel = WorkspaceFeedPanel(owner: owner, defaults: store)
    #expect(panel.layout == .timeline)
    #expect(store.object(forKey: key) == nil)
    let names = ["timeline", "log", "cards", "by-chat", "report", "lanes"]
    #expect(WorkspaceFeed.Layout.allCases.map(\.preferenceID) == names)
    for (layout, name) in zip(WorkspaceFeed.Layout.allCases, names) {
        panel.layout = layout
        let next = try #require(UserDefaults(suiteName: suite))
        #expect(next.persistentDomain(forName: suite) as? [String: String] == [key: name])
        let reopened = WorkspaceFeedPanel(owner: owner, defaults: next)
        #expect(reopened.layout == layout)
    }
    let other = MemoryDefaults()
    for malformed in ["", "Lanes", "future-layout", ["log"], 3] as [Any] {
        other.set(malformed, forKey: key)
        let different = WorkspaceFeedPanel(owner: owner, defaults: other)
        #expect(different.layout == .timeline)
    }
    owner.feed.layout = .log
    let isolated = WorkspaceFeedPanel(owner: owner)
    #expect(isolated.layout == .timeline && owner.feed.layout == .log)
    #expect(store.string(forKey: key) == "lanes")
}

private struct A3577Feed: View {
    @ObservedObject var panel: WorkspaceFeedPanel
    let snapshot: WorkspaceFeed

    var body: some View {
        WorkspaceTimeline(feed: snapshot, show: { _ in Issue.record("Unexpected navigation") },
                          openTest: { _ in Issue.record("Unexpected check") }, live: false,
                          filter: .checks, selection: $panel.layout)
    }
}

@MainActor private func a3577Picker(_ root: NSView) -> NSPopUpButton? {
    if let button = root as? NSPopUpButton, button.itemTitles.contains("Timeline") { return button }
    for view in root.subviews {
        if let button = a3577Picker(view) { return button }
    }
    return nil
}

@MainActor private func a3577Has(_ root: NSView, _ text: String) -> Bool {
    root.layoutSubtreeIfNeeded()
    var stack: [AnyObject] = [root]
    var seen = Set<ObjectIdentifier>()
    while let node = stack.popLast() {
        guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
        let value: (() -> Any?)? = node.accessibilityValue
        if node.accessibilityIdentifier?() == text || node.accessibilityLabel?() == text || value?() as? String == text { return true }
        stack += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    return false
}

@MainActor @Test func a3577_realPickerChangesPreserveTheFilterAndRestoreOnReopen() async throws {
    let owner = try Fixture.dockWindow(style: StyleModel(defaults: MemoryDefaults()))
    defer { owner.close() }
    owner.feed.open()
    var snapshot = try #require(owner.feed.feed)
    snapshot.waiting = []
    snapshot.history.removeAll { $0.filter == .checks }
    #expect(snapshot.count(.all) > 0 && snapshot.count(.checks) == 0)
    let store = MemoryDefaults()
    let panel = WorkspaceFeedPanel(owner: owner, defaults: store)
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: true), with: key)
    defer { _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: before), with: key) }
    let root = NSHostingView(rootView: A3577Feed(panel: panel, snapshot: snapshot))
    let window = host(root, size: NSSize(width: 320, height: 720))
    defer { window.close() }
    try await a923Until("the Feed view picker") { a3577Has(root, "feed.view") && a3577Has(root, "No matching activity") }
    let picker = try #require(a3577Picker(root))
    #expect(picker.itemTitles == WorkspaceFeed.Layout.allCases.map(\.rawValue))
    let menu = try #require(picker.menu)
    let index = try #require(menu.items.firstIndex { $0.title == "Report" })
    menu.performActionForItem(at: index)
    try await a923Until("the Report keeps Checks selected") {
        panel.layout == .report && a3577Has(root, "feed.summary") && a3577Has(root, "No matching activity")
    }
    Attachment.record(try Snapshotter.png(of: root, size: root.frame.size, scale: 1), named: "a3577-narrow.png")
    let reopened = WorkspaceFeedPanel(owner: owner, defaults: store)
    #expect(reopened.layout == .report)
    #expect(owner.feed.layout == .timeline)
}
