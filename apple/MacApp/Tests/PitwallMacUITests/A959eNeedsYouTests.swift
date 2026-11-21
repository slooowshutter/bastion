import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Tests of card A959e, from the Agents page's re-check: the page that moves on
// the screen as a whole gives each card of "Needs you" its delay anew. A move
// or a resize of the window, a group maximized or restored, the window going
// occluded or minimized (its cards take no click while it is not visible, and
// wait their delay anew when it is back). On the scripted hosts of
// A959NeedsYouTests, never on the screen.

/// The card of "Tie-break"'s request in front, past its delay.
@MainActor
private func a959eArmed(_ box: A959States) async throws -> (window: FixtureDock, dashboard: DashboardController, key: String) {
    let (window, dashboard) = try a959Window(box)
    let ask = try await a959Front(window, dashboard, box, "c-ask")
    let key = NeedsYouKey.request(ask.agent.hostID, "c-ask", "req-a")
    #expect(dashboard.model.needsYouArmed(key))
    return (window, dashboard, key)
}

@MainActor
private func a959eUntilOff(_ window: FixtureDock, _ dashboard: DashboardController, _ key: String, _ what: String) async throws {
    try await waitUntil(what, seconds: 30) {
        window.root.layoutSubtreeIfNeeded()
        return !dashboard.model.needsYouArmed(key)
    }
}

@MainActor @Test func a959e_aMoveOrAResizeOfTheWindowGivesTheCardItsDelayAnew() async throws {
    let box = A959States()
    let (window, dashboard, key) = try await a959eArmed(box)
    let nsWindow = try #require(window.dock.window)
    // The window moves on the screen: what was under the pointer is not there any more.
    NotificationCenter.default.post(name: NSWindow.didMoveNotification, object: nsWindow)
    try await a959eUntilOff(window, dashboard, key, "off after the move")
    box.advance(1)
    #expect(dashboard.model.needsYouArmed(key))
    // The window is resized (its height only: nothing in the page moves inside it).
    let size = try #require(nsWindow.contentView?.frame.size)
    nsWindow.setContentSize(NSSize(width: size.width, height: size.height + 40))
    try await a959eUntilOff(window, dashboard, key, "off after the resize")
    box.advance(1)
    #expect(dashboard.model.needsYouArmed(key))
}

@MainActor @Test func a959e_aGroupMaximizedOrRestoredGivesTheCardItsDelayAnew() async throws {
    let box = A959States()
    let (window, dashboard, key) = try await a959eArmed(box)
    let group = try #require(window.view.model.group(holding: DashboardController.panelID)).id
    window.view.change { $0.maximize(group) }
    try await a959eUntilOff(window, dashboard, key, "off after the maximize")
    box.advance(1)
    try await waitUntil("armed again", seconds: 30) {
        window.root.layoutSubtreeIfNeeded()
        return dashboard.model.needsYouArmed(key)
    }
    window.view.change { $0.restore() }
    try await a959eUntilOff(window, dashboard, key, "off after the restore")
}

@MainActor @Test func a959e_aWindowNotVisibleTakesNoClickAndBackItWaitsTheDelayAnew() async throws {
    let box = A959States()
    let (window, dashboard, key) = try await a959eArmed(box)
    let model = dashboard.model
    let sends = a959CountSends(model)
    let nsWindow = try #require(window.dock.window)
    // Occluded (a window never shown is not visible): its cards take no click.
    NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: nsWindow)
    try await a959eUntilOff(window, dashboard, key, "off while occluded")
    #expect(model.needsYou.windowHidden)
    let drawn = try a959Item(dashboard, "c-ask")
    #expect(!model.perform(try a959Button(drawn, "Deny").action, for: drawn))
    #expect(sends.count == 0)
    // Visible again: the card waits its delay anew, then takes the click.
    model.noteNeedsYouWindow(visible: true)
    #expect(!model.needsYouArmed(key))
    box.advance(1)
    #expect(model.needsYouArmed(key))
    // Minimized, then back.
    NotificationCenter.default.post(name: NSWindow.didMiniaturizeNotification, object: nsWindow)
    try await a959eUntilOff(window, dashboard, key, "off while minimized")
    NotificationCenter.default.post(name: NSWindow.didDeminiaturizeNotification, object: nsWindow)
    try await waitUntil("back", seconds: 30) { !model.needsYou.windowHidden }
    #expect(!model.needsYouArmed(key), "back, it waits its delay")
    box.advance(1)
    #expect(model.perform(try a959Button(drawn, "Deny").action, for: drawn))
    #expect(sends.count == 1)
}
