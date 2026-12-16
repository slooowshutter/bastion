import XCTest

@MainActor final class A4524SetupSummaryTests: XCTestCase {
    func test_a4524_setupFollowsTheSecondMacAndClearsOnSwap() throws {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--setup-failed", "--fixture-tool-comparison"])
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || chat.isHittable }
        if home.isHittable {
            // A temporary chat from a previous launch may be gone. Only a chat has the project rail.
            home.tap()
            Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
            let composer = Sim.wait(app, "composer.attach")
            Sim.until(15, "Live chat") { composer.isEnabled && composer.isHittable }
        }
        chat.tap()
        Sim.wait(app, "drawer.rail").tap()
        Sim.wait(app, "rail.settings").tap()
        let tools = Sim.wait(app, "settings.tools")
        if !tools.isHittable { app.swipeUp() }
        tools.tap()
        Sim.wait(app, "tools.compare").tap()
        let first = Sim.wait(app, "tools.compare.first")
        let second = Sim.wait(app, "tools.compare.second")
        let setup = Sim.element(app, "tools.compare.setup")
        let target = try XCTUnwrap(second.value as? String)
        XCTAssertFalse(setup.exists)
        @MainActor func check(_ mac: String) {
            let button = Sim.wait(app, "tools.compare.check")
            if !button.isHittable { app.swipeUp() }
            button.tap()
            Sim.until(15, "Show the second Mac’s Codex status") {
                setup.exists && setup.label.contains("on \(mac) compared with")
                    && setup.label.contains(mac == "Work Mac" ? "Signed in · Codex" : "Signed out · Codex")
            }
        }
        check(target)
        if !first.isHittable { app.swipeDown() }
        first.tap()
        app.buttons[target].firstMatch.tap()
        Sim.until(10, "Swap clears the old summary") { !setup.exists && first.value as? String == target }
        check(try XCTUnwrap(second.value as? String))
    }
}
