import XCTest

@MainActor
final class A3676PhoneHubTests: XCTestCase {
    private func reconnect(eventFirst: Bool) {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--setup-failed", "--fixture-hub-retry"] + (eventFirst ? ["--fixture-hub-event-first"] : []))
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.exists || chat.exists }
        (home.exists ? home : chat).tap()
        Sim.wait(app, "drawer.rail").tap()
        Sim.wait(app, "rail.settings").tap()
        let tools = Sim.wait(app, "settings.tools")
        if !tools.isHittable { app.swipeUp() }
        tools.tap()
        Sim.wait(app, "tools.done")
        let button = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'tools.retry.'")).firstMatch
        Sim.until(15, "A failed server can be retried") { button.exists }
        if !button.isHittable { app.swipeUp() }
        button.tap()
        let connected = app.staticTexts["Connected · 8 tools"]
        Sim.until(15, "The confirmed tool count replaces Try again") { connected.exists && !button.exists }
        if eventFirst { Sim.shot("tools-recovered") }
        Sim.wait(app, "tools.done").tap()
        Sim.wait(app, "settings.done").tap()
    }

    func test_a3676_theHostEventCanArriveBeforeTheReply() { reconnect(eventFirst: true) }
    func test_a3676_theReplyCanArriveBeforeTheHostEvent() { reconnect(eventFirst: false) }
}
