import AppKit
import SwiftUI
import Testing

@testable import BastionMacUI

@MainActor private func a3580Strip(_ view: NSView) -> NSScrollView? {
    // Narrow Overview has another horizontal scroller for its own filters.
    if let scroll = view as? NSScrollView, let root = scroll.window?.contentView,
       scroll.bounds.height > 0, scroll.bounds.height <= DashboardMetrics.header,
       topFrame(scroll, in: root).midY < DashboardMetrics.header { return scroll }
    for subview in view.subviews {
        if let scroll = a3580Strip(subview) { return scroll }
    }
    return nil
}

@MainActor private func a3580Page(_ id: DashboardPageID, in root: NSView) -> AnyObject? {
    root.layoutSubtreeIfNeeded()
    var pending: [AnyObject] = [root]
    var seen = Set<ObjectIdentifier>()
    while let node = pending.popLast() {
        guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
        if node.accessibilityIdentifier?() == "dash-nav-\(id.rawValue)" { return node }
        pending += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    return nil
}

@MainActor private func a3580Selected(_ id: DashboardPageID, in root: NSView) -> Bool {
    guard let window = root.window, let node = a3580Page(id, in: root),
          node.isAccessibilitySelected?() == true, let frame = node.accessibilityFrame?(),
          let strip = a3580Strip(root) else { return false }
    let viewport = window.convertToScreen(strip.convert(strip.bounds, to: nil))
    return frame.width > 0 && frame.height >= DashboardMetrics.pageItemHeight
        && frame.minX >= viewport.minX && frame.maxX <= viewport.maxX
}

@MainActor private func a3580Dashboard(
    _ layout: PageLayout, _ start: DashboardPageID, _ width: CGFloat,
    _ check: @MainActor (DashboardModel, NSView, NSWindow) async throws -> Void
) async throws {
    try await a2206Layout(layout) {
        let app: NSObject = NSApplication.shared
        let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
        _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: true), with: key)
        defer { _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: before), with: key) }
        let model = DashboardModel(style: StyleModel(defaults: MemoryDefaults()), defaults: MemoryDefaults())
        model.registeredApp = { nil }
        model.page = start
        let view = NSHostingView(rootView: DashboardView(model: model))
        view.sizingOptions = []
        let window = host(view, size: NSSize(width: width, height: 480))
        defer { window.close() }
        try await check(model, view, window)
    }
}

@MainActor @Test func a3580_reopeningAndNarrowingRevealTheSelectionWithoutLockingTheStrip() async throws {
    for layout in [PageLayout.classic, .notion] {
        try await a3580Dashboard(layout, .plans, 320) { model, root, window in
            try await a923Until("a direct opening reveals Plans") { a3580Selected(.plans, in: root) }
            let strip = try #require(a3580Strip(root))
            #expect(strip.contentView.bounds.minX > 0)
            let png = try Snapshotter.png(of: root, size: root.frame.size, scale: 2)
            Attachment.record(png, named: "a3580-\(layout.rawValue)-plans.png")
            let button = try #require(a3580Page(.plans, in: root)?.accessibilityFrame?())
            let point = CGPoint(x: button.midX - window.frame.minX,
                                y: window.frame.maxY - button.minY - DashboardMetrics.pageMarkBottom - DashboardMetrics.pageMarkHeight / 2)
            #expect(close(Snapshotter.color(in: png, at: point), model.look.tokens.text.color(), tolerance: 20))
            strip.contentView.scroll(to: .zero)
            strip.reflectScrolledClipView(strip.contentView)
            model.refresh()
            root.layoutSubtreeIfNeeded()
            #expect(strip.contentView.bounds.minX == 0 && model.page == .plans)
            model.cameForward()
            try await a923Until("bringing the tab back reveals Plans") { a3580Selected(.plans, in: root) }
            model.page = .overview
            do {
                try await a923Until("the strip returns to its first title") { a3580Selected(.overview, in: root) }
            } catch {
                let frame = a3580Page(.overview, in: root)?.accessibilityFrame?() ?? .zero
                let viewport = window.convertToScreen(strip.convert(strip.bounds, to: nil))
                Issue.record("Overview \(frame), header \(viewport), offset \(strip.contentView.bounds.minX), page \(model.page.rawValue)")
                Attachment.record(try Snapshotter.png(of: root, size: root.frame.size), named: "a3580-overview.png")
                throw error
            }
            #expect(strip.contentView.bounds.minX == 0)
            window.setContentSize(NSSize(width: 1512, height: 480))
            try await a923Until("the last title in the wide strip") { a3580Page(.plans, in: root) != nil && root.frame.width == 1512 }
            try #require(a3580Page(.plans, in: root)?.accessibilityPerformPress?() == true)
            try await a923Until("pressing Plans selects its page") { model.page == .plans && a3580Selected(.plans, in: root) }
            window.setContentSize(NSSize(width: 304, height: 480))
            try await a923Until("the selected title after a resize") { root.frame.width == 304 && a3580Selected(.plans, in: root) }
        }
    }
}

@MainActor @Test func a3580_trueCountsAndButtonFramesSurviveReducedAndFullMotion() async throws {
    try await a3580Dashboard(.classic, .overview, 500) { model, root, _ in
        let initial = try #require(a3580Page(.needsYou, in: root))
        #expect(initial.accessibilityLabel?() == "Needs you")
        let first = try #require(a3580Page(.overview, in: root)?.accessibilityFrame?())
        let previous = Motion.systemReduces
        defer { Motion.systemReduces = previous }
        for (index, motion) in [Motion.Choice.less, .system, .full].enumerated() {
            Motion.systemReduces = { motion == .system }
            AppearanceSettings.current.motion = motion
            let count = index + 9
            model.read = {
                DashboardState(leads: (0..<count).map {
                    DashboardAgent(id: "c\($0)", hostID: "h", workspaceID: "w", name: "Chat", model: "", task: "", status: .needsYou)
                })
            }
            model.refresh()
            try await a923Until("the page says the actual count") {
                a3580Page(.needsYou, in: root)?.accessibilityLabel?() == "Needs you, \(count) waiting"
            }
            #expect(a3580Page(.overview, in: root)?.accessibilityFrame?() == first)
        }
        let prior = try #require(a3580Page(.needsYou, in: root)?.accessibilityFrame?())
        try #require(a3580Page(.needsYou, in: root)?.accessibilityPerformPress?() == true)
        try await a923Until("the same button is selected") { model.page == .needsYou && a3580Selected(.needsYou, in: root) }
        #expect(a3580Page(.needsYou, in: root)?.accessibilityFrame?() == prior)
    }
}
