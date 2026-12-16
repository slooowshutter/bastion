import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

private struct A4502Header: View {
    let model: DashboardModel
    let width: CGFloat
    let notion: Bool
    var request: DashboardPageFocus?
    @FocusState private var focus: DashboardPageFocus?

    var body: some View {
        DashboardHeader(model: model, width: width, notion: notion, focus: $focus)
            .onChange(of: request) { focus = request }
    }
}

@MainActor private func a4502Button(_ id: String, in view: NSView) -> AnyObject? {
    view.layoutSubtreeIfNeeded()
    var pending: [AnyObject] = [view]
    var seen = Set<ObjectIdentifier>()
    while let item = pending.popLast() {
        guard seen.insert(ObjectIdentifier(item)).inserted else { continue }
        if item.accessibilityIdentifier?() == id { return item }
        pending += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    return nil
}

@MainActor @Test func a4502_failuresFollowLiveTurnsWithoutChangingRequestsOrSelection() async throws {
    let kit: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = kit.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = kit.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = kit.perform(set, with: NSNumber(value: before), with: key) }

    try await withFixApp { app, dock in
        try await a35Until("the connected Mac") { app.hosts["rec-box"]?.state.epoch != nil }
        var work = WorkState()
        work.projects = [.with { $0.projectID = "p-app"; $0.name = "Study"; $0.createdMs = 1; $0.kind = .git }]
        work.workspaces = [a959Workspace("workspace", "Research")]
        var failed = a959Chat("failed", "workspace", state: .exited, minutesAgo: 2)
        failed.lastSeq = 10
        failed.lastTurn.status = .failed
        failed.lastTurn.seq = 8
        failed.lastTurn.completedMs = failed.activeMs
        let waiting = a959Chat("waiting", "workspace", minutesAgo: 1)
        dock.controller.attachDashboard()
        let model = try #require(dock.controller.dashboard?.model)
        model.registeredApp = { [weak app] in app }
        dock.controller.openDashboard(page: .agents, alone: true)
        model.openChat = { _ in Issue.record("Focusing Needs you opened a chat") }

        let layouts: [(CGFloat, Bool)] = [(320, true), (320, false), (1512, true)]
        for (width, notion) in layouts {
            work.chats = [failed, waiting]
            app.hosts["rec-box"]?.work = work
            model.refresh()
            let view = NSHostingView(rootView: A4502Header(model: model, width: width, notion: notion))
            view.sizingOptions = []
            let window = host(view, size: NSSize(width: width, height: DashboardMetrics.header))
            defer { window.close() }
            @MainActor func check(_ label: String, waiting: Int) async throws {
                try await a923Until("\(label) at \(width)") {
                    a4502Button("dash-nav-needs-you", in: view)?.accessibilityLabel?() == label
                }
                #expect(model.needsYouPageCount == waiting && model.waitingCount == waiting)
                #expect(model.page == .agents && model.activeAtWorkMenu == nil)
            }
            try await check("Needs you, 1 waiting, 1 failed", waiting: 1)
            view.rootView.request = .page(.needsYou)
            try await a923Until("focused Needs you fits beside At work at \(width)") {
                guard let page = a4502Button("dash-nav-needs-you", in: view),
                      let frame = page.accessibilityFrame?(), let pill = a4502Button("dash-at-work", in: view),
                      let end = pill.accessibilityFrame?() else { return false }
                return page.accessibilityRole?() == NSAccessibility.Role.button
                    && frame.width > 0 && frame.minX >= window.frame.minX && frame.maxX <= end.minX
                    && pill.accessibilityLabel?() == "At work: 0 running, 1 need you, 1 failed"
            }
            work.chats = [failed]
            app.hosts["rec-box"]?.work = work
            model.refresh()
            try await check("Needs you, 1 failed", waiting: 0)
            app.hosts["rec-box"]?.connectionState = .disconnected
            model.refresh()
            try await check("Needs you", waiting: 0)
            app.hosts["rec-box"]?.connectionState = .ready
            model.refresh()
            try await check("Needs you, 1 failed", waiting: 0)
            work.chats = [waiting]
            app.hosts["rec-box"]?.work = work
            model.refresh()
            try await check("Needs you, 1 waiting", waiting: 1)
        }
    }
}
