import AppKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor private func a3789Node(_ id: String, in view: NSView) -> AnyObject? {
    view.layoutSubtreeIfNeeded()
    var stack: [AnyObject] = [view]
    var seen = Set<ObjectIdentifier>()
    while let node = stack.popLast() {
        guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
        if node.accessibilityIdentifier?() == id { return node }
        stack += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    return nil
}

private struct A3789Header: View {
    let model: DashboardModel
    let width: CGFloat
    var request: DashboardPageFocus?
    @FocusState private var focus: DashboardPageFocus?

    var body: some View {
        DashboardHeader(model: model, width: width, notion: true, focus: $focus)
            .background(Color(model.look.tokens.work))
            .onChange(of: request) { focus = request }
    }
}

@MainActor @Test func a3789_focusRevealsAnyPageWithoutChangingSelectionReadingOrOpening() async throws {
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = app.perform(set, with: NSNumber(value: before), with: key) }

    let model = DashboardModel(style: StyleModel(defaults: MemoryDefaults()), defaults: MemoryDefaults())
    model.registeredApp = { nil }
    model.read = {
        DashboardState(leads: [DashboardAgent(id: "chat", hostID: "host", workspaceID: "workspace",
                                              name: "Chat", model: "", task: "", status: .needsYou)])
    }
    model.refresh()
    model.read = { Issue.record("Focus caused a read"); return DashboardState() }
    model.openChat = { _ in Issue.record("Focus opened a chat") }
    for width: CGFloat in [320, 1512] {
        let header = A3789Header(model: model, width: width)
        let view = NSHostingView(rootView: header)
        view.sizingOptions = []
        let window = host(view, size: NSSize(width: width, height: DashboardMetrics.header))
        defer { window.close() }

        @MainActor func revealed(_ id: DashboardPageID) -> Bool {
            guard let page = a3789Node("dash-nav-" + id.rawValue, in: view),
                  let frame = page.accessibilityFrame?(), let pill = a3789Node("dash-at-work", in: view),
                  let end = pill.accessibilityFrame?() else { return false }
            return frame.minX >= window.frame.minX && frame.maxX <= end.minX && frame.width > 0
        }

        try await a923Until("Overview and At work at \(width)") { revealed(.overview) }
        let pill = try #require(a3789Node("dash-at-work", in: view))
        #expect(pill.accessibilityLabel?() == "At work: 0 running, 1 need you")
        #expect(pill.accessibilityRole?() == NSAccessibility.Role.button)
        #expect(a3789Node("dash-nav-needs-you", in: view)?.accessibilityLabel?() == "Needs you, 1 waiting")
        view.rootView.request = .page(.plans)
        try await a923Until("focused Plans at \(width)") { revealed(.plans) }
        #expect(a3789Node("dash-nav-plans", in: view)?.isAccessibilitySelected?() != true)
        Attachment.record(try Snapshotter.png(of: view, size: view.bounds.size), named: "a3789-plans-\(Int(width)).png")
        view.rootView.request = .page(.overview)
        try await a923Until("focused Overview at \(width)") { revealed(.overview) }
        #expect(a3789Node("dash-nav-overview", in: view)?.isAccessibilitySelected?() == true)
        if width == 1512 {
            for page in DashboardPage.shown {
                let button = try #require(a3789Node("dash-nav-" + page.id.rawValue, in: view))
                #expect(button.accessibilityRole?() == NSAccessibility.Role.button)
                #expect(button.accessibilityLabel?()?.hasPrefix(page.title) == true)
            }
        }
        #expect(model.page == .overview && model.activeAtWorkMenu == nil)
    }
}

@MainActor @Test func a3789_onlyLiveUnmodifiedFocusedButtonsHandleReturnOrSpace() throws {
    let (dock, dashboard) = try a959Window(A959States())
    defer { dock.dock.window?.close() }
    dashboard.view.window?.makeFirstResponder(nil)
    let model = dashboard.model
    let keys = DashboardPageKeys(model)
    let plans = DashboardPageFocus.page(.plans)
    #expect(!keys.handle(plans, focused: nil, key: .return, modifiers: []))
    #expect(!keys.handle(plans, focused: .atWork, key: .space, modifiers: []))
    for key in [KeyEquivalent.tab, .escape, .rightArrow, "a"] {
        #expect(!keys.handle(plans, focused: plans, key: key, modifiers: []))
    }
    for flags in [EventModifiers.control, .command, .option, .shift] {
        #expect(!keys.handle(plans, focused: plans, key: .return, modifiers: flags))
        #expect(!keys.handle(plans, focused: plans, key: .space, modifiers: flags))
    }
    let window = try #require(dashboard.view.window)
    let text = NSTextView(frame: .zero)
    dashboard.view.addSubview(text)
    try #require(window.makeFirstResponder(text))
    #expect(!keys.handle(plans, focused: plans, key: .space, modifiers: []))
    text.removeFromSuperview()
    window.makeFirstResponder(nil)
    let layer = NSView(frame: dock.root.bounds)
    dock.root.addSubview(layer)
    #expect(keys.handle(plans, focused: plans, key: .space, modifiers: []))
    #expect(model.page == .needsYou)
    layer.removeFromSuperview()
    try #require(model.page == .needsYou)
    try #require(keys.handle(plans, focused: plans, key: .return, modifiers: []))
    #expect(model.page == .plans)
    let overview = DashboardPageFocus.page(.overview)
    #expect(keys.handle(overview, focused: overview, key: .space, modifiers: []))
    #expect(model.page == .plans)
    #expect(DashboardPageKeys(model).handle(overview, focused: overview, key: .space, modifiers: []))
    #expect(model.page == .overview)
    let old = DashboardPageKeys(model)
    model.cameForward()
    #expect(old.handle(plans, focused: plans, key: .return, modifiers: []))
    model.needsYou.windowHidden = true
    #expect(DashboardPageKeys(model).handle(plans, focused: plans, key: .return, modifiers: []))
    #expect(model.page == .overview)
}

@MainActor @Test func a3789_nativeMenuDismissalReturnsFocusOnlyToTheSameVisit() throws {
    let (dock, dashboard) = try a959Window(A959States())
    defer { dock.dock.window?.close() }
    dashboard.view.window?.makeFirstResponder(nil)
    let model = dashboard.model
    let keys = DashboardPageKeys(model)
    var restored = 0
    var presented = 0
    let present: (NSMenu) -> Bool = { menu in
        presented += 1
        #expect(model.activeAtWorkMenu === menu)
        #expect(menu.items.contains { $0.identifier?.rawValue == "dash-open-agent-at-work-c-ask" })
        #expect(menu.items.contains { $0.title == "Needs you" && !$0.isEnabled })
        return false
    }
    #expect(!keys.handle(.atWork, focused: .atWork, key: .escape, modifiers: [], present: present))
    #expect(!keys.handle(.atWork, focused: .atWork, key: .return, modifiers: .command, present: present))
    #expect(presented == 0)
    for key in [KeyEquivalent.space, .return] {
        let handled = keys.handle(.atWork, focused: .atWork, key: key, modifiers: [], present: present) { restored += 1 }
        #expect(handled && model.activeAtWorkMenu == nil)
    }
    #expect(presented == 2 && restored == 2)
    for picked in [true, false] {
        let current = DashboardPageKeys(model)
        let handled = current.handle(.atWork, focused: .atWork, key: .return, modifiers: [], present: { _ in
            if !picked { model.cameForward() }
            return picked
        }) { restored += 1 }
        #expect(handled && model.activeAtWorkMenu == nil)
    }
    #expect(restored == 2)
    #expect(keys.handle(.atWork, focused: .atWork, key: .return, modifiers: [], present: present))
    #expect(presented == 2 && model.page == .needsYou)
}
