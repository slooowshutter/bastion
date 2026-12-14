import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

private let expand3686 = "getStarted.expand"

@MainActor private func a3686Resize(_ dock: DockAppHost, _ width: CGFloat) {
    dock.window?.setContentSize(NSSize(width: width, height: 720))
    dock.rootView.layoutSubtreeIfNeeded()
}

@MainActor @Test func a3686_expandWithSpacePreservesTheCurrentStepFocusAndMachineReading() async throws {
    let calls = Shared<[BNKeepAwake?]>([])
    try await withFixApp(answer: { command in
        switch command.body {
        case .readMachineHealth:
            calls.change { $0.append(nil) }
            return .machineHealth(.with { $0.os = "macos"; $0.keepAwake = .off })
        case .setKeepAwake(let change):
            calls.change { $0.append(change.keepAwake) }
            return .error(.with { $0.code = .failedPrecondition })
        case .checkAgent(let check):
            return .agentStatus(.with { $0.agentID = check.agentID; $0.found = true; $0.login = .loggedIn })
        default: return nil
        }
    }) { app, dock in
        let box = "rec-box"
        try await a35Until("the host state") { app.hosts[box]?.state.epoch != nil }
        app.hosts[box]?.welcomeOS = "macos"
        let window = try #require(dock.window)
        let setup = app.getStarted
        setup.show()
        setup.send(.choose(machineID: box))
        try await a35Until("the selected agents") {
            setup.model.facts.tools[.claude]?.isReady == true && setup.model.facts.tools[.codex]?.isReady == true
        }
        setup.send(.next)
        try await a35Until("the one confirmed reading") { setup.sleepRow?.phase == .ready }
        let row = try #require(setup.sleepRow)
        a3686Resize(dock, 1080)
        let group = try #require(dock.dockView.model.group(holding: GetStartedController.panelID))
        let progress = setup.model.progress
        let button = try #require(find(setup.view, expand3686) as? GSButton)
        #expect(dock.dockView.model.maximized == nil && progress.current == .machine)
        #expect(button.accessibilityLabel() == "Expand setup")
        #expect(setup.view.bounds.contains(button.convert(button.bounds, to: setup.view)))
        let progressBar = try #require(find(setup.view, GetStartedID.progress))
        #expect(setup.view.bounds.contains(progressBar.convert(progressBar.bounds, to: setup.view)))
        Attachment.record(try Snapshotter.png(of: dock.rootView, size: dock.rootView.bounds.size, scale: 1), named: "a3686-narrow.png")
        #expect(window.makeFirstResponder(button))
        button.keyDown(with: try #require(keyEvent(" ", code: 49)))
        dock.rootView.layoutSubtreeIfNeeded()
        #expect(dock.dockView.model.maximized == group.id && setup.model.progress == progress)
        #expect(setup.sleepRow === row && calls.value == [nil])
        #expect(find(setup.view, expand3686) == nil)
        let next = try #require(find(setup.view, GetStartedID.next))
        #expect(window.firstResponder === next)
        a3686Resize(dock, 940)
        let heading = try #require(find(setup.view, GetStartedID.pageTitle) as? NSTextField)
        #expect(heading.frame.width >= fittedSize(heading).width)
        let toggle = try #require(find(setup.view, "getStarted.sleep.switch"))
        #expect(setup.view.bounds.contains(toggle.convert(toggle.bounds, to: setup.view)))
        Attachment.record(try Snapshotter.png(of: dock.rootView, size: dock.rootView.bounds.size, scale: 1), named: "a3686-expanded.png")
        dock.closeGetStarted()
        #expect(dock.dockView.model.maximized == nil && setup.sleepRow == nil)
    }
}

@MainActor @Test func a3686_resizeAndFirstRunNeverMaximizeBehindTheOwnersBack() async throws {
    try await withFixApp { app, dock in
        let setup = app.getStarted
        setup.show()
        a3686Resize(dock, 940)
        let first = try #require(find(setup.view, expand3686) as? GSButton)
        #expect(setup.view.bounds.contains(first.convert(first.bounds, to: setup.view)))
        a3686Resize(dock, 1800)
        #expect(find(setup.view, expand3686) == nil)
        first.press()
        #expect(dock.dockView.model.maximized == nil)
        a3686Resize(dock, 940)
        let second = try #require(find(setup.view, expand3686) as? GSButton)
        dock.openGetStarted(setup.panel, alone: true)
        dock.rootView.layoutSubtreeIfNeeded()
        #expect(find(setup.view, expand3686) == nil)
        second.press()
        #expect(dock.dockView.model.maximized != nil && setup.model.progress.current == .welcome)
        dock.closeGetStarted()
        #expect(dock.dockView.model.maximized == nil)
    }
}

@MainActor @Test func a3686_hiddenClosedReplacedOrCoveredSetupIgnoresOldPresses() async throws {
    try await withFixApp { app, dock in
        let setup = app.getStarted
        setup.show()
        a3686Resize(dock, 1080)
        let first = try #require(find(setup.view, expand3686) as? GSButton)
        let sheet = NSTextField(frame: dock.rootView.bounds)
        dock.setSheet(sheet)
        let window = try #require(dock.window)
        #expect(window.makeFirstResponder(sheet))
        let responder = window.firstResponder
        first.press()
        #expect(window.firstResponder === responder && dock.dockView.model.maximized == nil)
        dock.setSheet(nil)
        dock.dockView.register(DockPanel(id: GetStartedController.panelID, title: "Replacement", isWork: true, view: NSView()))
        first.press()
        #expect(dock.dockView.model.maximized == nil)
        dock.dockView.register(setup.panel)
        let group = try #require(dock.dockView.model.group(holding: GetStartedController.panelID))
        dock.dockView.change { $0.move(DockAppHost.searchID, to: group.id, at: 0) }
        first.press()
        #expect(setup.view.window == nil && dock.dockView.model.maximized == nil)
        setup.show()
        dock.rootView.layoutSubtreeIfNeeded()
        let second = try #require(find(setup.view, expand3686) as? GSButton)
        dock.closeGetStarted()
        second.press()
        #expect(!setup.isOpen)
        setup.show()
        dock.rootView.layoutSubtreeIfNeeded()
        let active = try #require(find(setup.view, expand3686) as? GSButton)
        first.press()
        second.press()
        #expect(dock.dockView.model.maximized == nil)
        #expect(active.accessibilityPerformPress())
        #expect(dock.dockView.model.maximized != nil && setup.model.progress.current == .welcome)
    }
}

@MainActor @Test func a3686_aTooSmallWindowCanScrollAcrossBothColumnsWithoutExpanding() async throws {
    try await withFixApp { app, dock in
        let window = try #require(dock.window)
        window.minSize = .zero
        let setup = app.getStarted
        setup.show()
        dock.openGetStarted(setup.panel, alone: true)
        a3686Resize(dock, 660)
        let title = try #require(find(setup.view, GetStartedID.pageTitle))
        let scroll = try #require(title.enclosingScrollView)
        let page = try #require(scroll.documentView)
        #expect(scroll.hasHorizontalScroller && page.bounds.width > scroll.bounds.width)
        #expect(find(setup.view, expand3686) == nil)
        _ = title.scrollToVisible(title.bounds)
        #expect(scroll.documentVisibleRect.intersects(title.convert(title.bounds, to: page)))
        let next = try #require(find(setup.view, GetStartedID.next))
        _ = next.scrollToVisible(next.bounds)
        #expect(scroll.documentVisibleRect.contains(next.convert(next.bounds, to: page)))
        #expect(setup.model.progress.current == .welcome)
    }
}
