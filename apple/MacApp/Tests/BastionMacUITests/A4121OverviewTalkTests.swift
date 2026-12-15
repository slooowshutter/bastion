import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor private func button21(_ id: String, in view: NSView) -> AnyObject? {
    view.layoutSubtreeIfNeeded()
    var nodes = [view as AnyObject]
    var seen = Set<ObjectIdentifier>()
    while let node = nodes.popLast() {
        guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
        if node.accessibilityIdentifier?() == id { return node }
        // SwiftUI can propagate the enclosing Talks page's identifier onto its buttons.
        if id == "talk.show", node.accessibilityRole?() == NSAccessibility.Role.button,
           node.accessibilityLabel?() == "Talk…" { return node }
        nodes += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    return nil
}

@MainActor @Test func a4121_bothOverviewsOfferTalkAndTheRegularHistoryButtonRemains() async throws {
    let application: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let previous = application.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = application.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = application.perform(set, with: NSNumber(value: previous), with: key) }

    for layout in [PageLayout.classic, .notion] {
        try await withFixApp { app, dock in
            let board = try #require(dock.controller.dashboard)
            let model = board.model
            let parent = try #require(dock.controller.window)
            try #require(!parent.isVisible)
            model.registeredApp = { [weak app] in app }
            model.layout = { layout }
            dock.controller.home.show(page: .overview)
            let view = board.view
            view.frame = NSRect(x: 0, y: 0, width: layout == .classic ? 380 : 1100, height: 780)
            try await a35Until("the Overview shortcut") { button21("overview.talk", in: view) != nil }
            let entry = try #require(button21("overview.talk", in: view))
            #expect(entry.accessibilityLabel?() == "Talk…")
            #expect(entry.accessibilityRole?() == NSAccessibility.Role.button)
            #expect(entry.isAccessibilityEnabled?() == true)
            #expect(model.page == .overview && !model.talkRoom.ready)
            // Exercise normal navigation without asking AppKit to present a sheet.
            model.page = .talks
            try await a35Until("the regular Talks button") { button21("talk.show", in: view) != nil }
            #expect(button21("overview.talk", in: view) == nil)
            #expect(!model.takeOverviewTalk() && model.talkRoom.session.phase == .idle)
            #expect(parent.attachedSheet == nil && !parent.isVisible)
        }
    }
}

@MainActor @Test func a4121_oneHandoffAndNoRepeatAcrossWidthChangesAndDismissal() async throws {
    try await withFixApp { app, dock in
        let board = try #require(dock.controller.dashboard)
        let model = board.model
        model.registeredApp = { [weak app] in app }
        dock.controller.home.show(page: .overview)
        let view = board.view
        view.frame = NSRect(x: 0, y: 0, width: 380, height: 780)
        view.layoutSubtreeIfNeeded()
        let destination = try #require(model.talkDestination)
        let room = model.talkRoom
        try #require(!room.ready && room.choices.isEmpty)
        // Consume on the same actor turn, before SwiftUI can present the native sheet.
        model.openOverviewTalk(destination, visit: model.overviewVisit)
        try #require(model.page == .talks)
        try #require(model.takeOverviewTalk())
        #expect(!model.takeOverviewTalk())
        room.show(model)
        try #require(room.ready && room.selected == "rec-box")
        let session = room.session
        view.frame.size.width = 1100
        view.layoutSubtreeIfNeeded()
        await Task.yield()
        #expect(room.ready && room.session === session)
        #expect(session.phase == .idle && !session.holding && session.lines.isEmpty)
        #expect(!model.takeOverviewTalk())
        room.close()
        view.frame.size.width = 380
        view.layoutSubtreeIfNeeded()
        await Task.yield()
        #expect(!model.takeOverviewTalk() && !room.ready && room.selected == nil)
        #expect(room.session.phase == .idle && view.window?.attachedSheet == nil)
        #expect(view.window?.isVisible == false)
    }
}

@MainActor @Test func a4121_retainedActionsAndInterruptedRequestsNeverOpenAnotherPanel() async throws {
    try await withFixApp { app, dock in
        let board = try #require(dock.controller.dashboard)
        let model = board.model
        model.registeredApp = { [weak app] in app }
        dock.controller.home.show(page: .overview)
        board.view.frame = NSRect(x: 0, y: 0, width: 1100, height: 780)
        board.view.layoutSubtreeIfNeeded()
        let destination = try #require(model.talkDestination)
        let visit = model.overviewVisit
        try #require(destination.target != nil)
        model.noteNeedsYouWindow(visible: false)
        model.openOverviewTalk(destination, visit: visit)
        #expect(model.page == .overview)
        model.noteNeedsYouWindow(visible: true)
        model.cameForward()
        model.openOverviewTalk(destination, visit: visit)
        #expect(model.page == .overview)
        model.openOverviewTalk(destination, visit: model.overviewVisit)
        try #require(model.page == .talks)
        #expect(model.takeOverviewTalk())
        #expect(!model.takeOverviewTalk())
        #expect(!model.talkRoom.ready && model.talkRoom.session.phase == .idle)
        model.page = .overview
        let next = model.overviewVisit
        model.openOverviewTalk(destination, visit: next)
        try #require(model.page == .talks)
        model.page = .overview
        model.openOverviewTalk(destination, visit: next)
        #expect(model.page == .overview)
        model.page = .talks
        #expect(!model.takeOverviewTalk())

        model.page = .overview
        let connection = try #require(app.hosts["rec-box"])
        let shown = model.overviewVisit
        app.hosts["rec-box"]?.connectionState = .disconnected
        model.openOverviewTalk(destination, visit: shown)
        #expect(model.page == .overview)
        app.hosts["rec-box"] = connection
        model.openOverviewTalk(destination, visit: model.overviewVisit)
        try #require(model.page == .talks)
        app.hosts["rec-box"]?.connectionState = .disconnected
        model.refresh()
        app.hosts["rec-box"] = connection
        #expect(!model.takeOverviewTalk())

        model.page = .overview
        model.openOverviewTalk(destination, visit: model.overviewVisit)
        try #require(model.page == .talks)
        model.noteNeedsYouWindow(visible: false)
        #expect(!model.takeOverviewTalk())
        model.noteNeedsYouWindow(visible: true)
        #expect(!model.takeOverviewTalk())
        model.page = .overview
        model.isFixture = true
        #expect(model.talkDestination == nil)
        model.openOverviewTalk(destination, visit: model.overviewVisit)
        #expect(model.page == .overview && !model.takeOverviewTalk())
        #expect(model.talkRoom.session.phase == .idle)
    }
}
