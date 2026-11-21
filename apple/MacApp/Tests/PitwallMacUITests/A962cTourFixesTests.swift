import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Tests of card A962c: what A962b's check found. ⌘W during a tour ends it
// only from the tour's own window; the tour's window never goes full screen
// or joins a tab, and saves nothing into the owner's settings; with Settings
// in front and no tour the menu's items act as before, the app's window
// brought forward first; during a tour the Dashboard and "Reset the layout"
// act on the tour's window, never the hidden real one. No window is shown.

extension A962TourTests {
    @Test func a962c_closeWindowDuringATourClosesTheWindowInFrontAndEndsTheTourOnlyFromItsOwn() async throws {
        try await withA962bApp { bench in
            bench.commands.startTour(handOff: false)
            let presenter = try #require(TourPresenter.current)
            presenter.tour.pace = 0
            let sample = try #require(presenter.tour.window.window)
            // Settings in front of the tour: ⌘W closes Settings, and the tour plays on.
            let other = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled, .closable], backing: .buffered, defer: true)
            other.isReleasedWhenClosed = false
            let closed = Shared(false)
            let watch = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: other, queue: nil) { _ in closed.value = true }
            defer { NotificationCenter.default.removeObserver(watch) }
            bench.commands.keyWindow = { other }
            let close = try bench.item(.closeTerminal)
            #expect(bench.commands.validateMenuItem(close) && close.title == "Close Window")
            #expect(try bench.press("w"))
            #expect(closed.value, "⌘W closed the window in front")
            #expect(TourPresenter.current === presenter && presenter.tour.isActive, "the tour plays on")
            // The tour's own window in front: ⌘W ends the tour.
            bench.commands.keyWindow = { sample }
            #expect(bench.commands.validateMenuItem(close) && close.title == "Close Window")
            #expect(try bench.press("w"))
            #expect(TourPresenter.current == nil && !presenter.tour.isActive && bench.hidden == 1)
            // No window in front: ⌘W ends a tour too.
            bench.commands.keyWindow = { nil }
            bench.commands.startTour(handOff: false)
            let again = try #require(TourPresenter.current)
            #expect(try bench.press("w"))
            #expect(TourPresenter.current == nil && !again.tour.isActive && bench.hidden == 2)
        }
    }

    @Test func a962c_theToursWindowNeverGoesFullScreenNorJoinsATabAndSavesNoSettings() async throws {
        try await withA962bApp { bench in
            bench.commands.startTour(handOff: false)
            let presenter = try #require(TourPresenter.current)
            presenter.tour.pace = 0
            let sample = try #require(presenter.tour.window.window)
            #expect(sample.tabbingMode == .disallowed, "never a tab of a full-screen window")
            #expect(sample.collectionBehavior.contains(.fullScreenNone) && !sample.collectionBehavior.contains(.fullScreenPrimary))
            // The sample's command bar keeps its recents in the run only.
            #expect(presenter.tour.window.palette.defaults == nil)
            presenter.tour.window.palette.fileShown(TourSample.route)
            #expect(presenter.tour.window.palette.defaults == nil)
            // The real window's frame stays: the tour's window was not moved.
            let frame = try #require(bench.app.host.window).frame
            presenter.end()
            #expect(bench.app.host.window?.frame == frame)
        }
    }

    @Test func a962c_withSettingsInFrontAndNoTourTheItemsBringTheAppForwardThenAct() async throws {
        try await withA962bApp { bench in
            try await bench.connect()
            let before = await bench.sent()
            let window = try #require(bench.app.host.window)
            let settings = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled, .closable], backing: .buffered, defer: true)
            settings.isReleasedWhenClosed = false
            var forward: [NSWindow] = []
            bench.commands.bringForward = { forward.append($0) }
            bench.commands.keyWindow = { settings }
            #expect(bench.commands.modelMayAct && !bench.commands.appIsInFront)
            for command in [AppCommands.Command.agents, .usage, .workspaces, .newChat, .newTerminal, .getStarted, .playTour] {
                #expect(bench.commands.validateMenuItem(try bench.item(command)), "\(command) is on with Settings in front")
            }
            // ⌘T: the app's window comes forward, then the terminal is asked of the host.
            #expect(try bench.press("t"))
            #expect(forward.count == 1 && forward.first === window)
            try await a35Until("⌘T reached the host") { await bench.sent() == before + ["open_terminal"] }
            // Workspaces: forward again, then its tab in front.
            #expect(try bench.press("l", [.command, .shift]))
            #expect(forward.count == 2)
            // While a tour plays they are off, Settings in front or not.
            bench.commands.startTour(handOff: false)
            for command in [AppCommands.Command.agents, .usage, .workspaces, .newChat, .newTerminal, .getStarted, .playTour] {
                #expect(!bench.commands.validateMenuItem(try bench.item(command)), "\(command) is off during a tour")
            }
            _ = try bench.press("t")
            #expect(forward.count == 2, "nothing comes forward during a tour")
            TourPresenter.current?.end()
            #expect(try bench.press("t"))
            try await a35Until("the barrier") { await bench.sent().count == before.count + 2 }
            #expect(await bench.sent() == before + ["open_terminal", "open_terminal"], "nothing else, during the tour")
        }
    }

    @Test func a962c_duringATourTheDashboardAndResetTheLayoutActOnTheToursWindow() async throws {
        try await withA962bApp { bench in
            let real = bench.dock.controller
            // No tour: the dock window in front, else the first one open, as before.
            #expect(DockWindowController.inFront != nil)
            bench.commands.startTour(handOff: false)
            let presenter = try #require(TourPresenter.current)
            presenter.tour.pace = 0
            #expect(DockWindowController.inFront === presenter.tour.window, "the tour's window, never the hidden real one")
            #expect(DockWindowController.inFront !== real)

            // Dev → Reset the layout: the tour's window takes its default layout; the real one is not touched.
            let realLayout = real.dock.model
            presenter.tour.window.dock.change { $0 = TourController.layout(before: .changes) }
            let dev = DevMenu.make(style: StyleModel(defaults: try #require(UserDefaults(suiteName: bench.suite))))
            let reset = try #require(dev.submenu?.items.first { $0.title == "Reset the layout" })
            _ = NSApp.sendAction(try #require(reset.action), to: reset.target, from: reset)
            #expect(presenter.tour.window.dock.model == presenter.tour.window.dock.standard)
            #expect(real.dock.model == realLayout)

            // Shell → Dashboard: the tour's window has none, so the item is off; the real window's is never opened.
            let dashboard = DashboardMenu.makeItem()
            let target = try #require(dashboard.target as? NSMenuItemValidation)
            #expect(!target.validateMenuItem(dashboard))
            presenter.end()
            #expect(DockWindowController.inFront !== presenter.tour.window)
        }
    }
}
