import XCTest

@MainActor
final class A3536PhoneToolsTests: XCTestCase {
    func test_a3536_openToolsFromSettingsReadHubAndReturn() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture"])
        let home = Sim.element(app, "screen.home")
        Sim.until(30, "Dashboard or last chat") { home.exists || Sim.element(app, "chat.menu").exists }
        if !home.exists {
            Sim.wait(app, "chat.menu").tap()
            Sim.wait(app, "drawer.dashboard").tap()
        }
        let settings = Sim.wait(app, "home.usage.settings")
        for _ in 0..<4 where !settings.isHittable { app.swipeUp() }
        settings.tap()
        let tools = Sim.wait(app, "settings.tools")
        for _ in 0..<4 where !tools.isHittable { app.swipeUp() }
        tools.tap()
        Sim.wait(app, "tools.machine")
        XCTAssertTrue(app.staticTexts["GitHub logins"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["MCP servers"].waitForExistence(timeout: 10))
        Sim.shot("tools-summary")
        Sim.wait(app, "tools.done").tap()
        Sim.wait(app, "settings.done").tap()
        Sim.wait(app, "screen.home")
    }
}
