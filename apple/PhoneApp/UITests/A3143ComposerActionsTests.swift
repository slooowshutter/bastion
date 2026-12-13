import XCTest

@MainActor
final class A3143ComposerActionsTests: XCTestCase {
    private func sheet() -> XCUIApplication {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--setup-failed"])
        Sim.until(30, "Dashboard or last chat") {
            Sim.element(app, "home.menu").exists || Sim.element(app, "chat.menu").exists
        }
        if Sim.element(app, "home.menu").exists {
            Sim.wait(app, "home.menu").tap()
        } else {
            Sim.wait(app, "chat.menu").tap()
        }
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        Sim.wait(app, "screen.chat", 10)
        let button = Sim.wait(app, "composer.attach", 15)
        Sim.until(10, "chat can accept an attachment") { button.isEnabled && button.isHittable }
        button.tap()
        XCTAssertTrue(app.buttons["Camera"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Photos"].exists)
        XCTAssertTrue(app.buttons["Files"].exists)
        return app
    }

    func test_a3143_changesOnThisWorkspace() {
        let app = sheet()
        Sim.shot("attachment-actions")
        app.buttons["Changes"].tap()
        Sim.wait(app, "sheet.changes", 10)
        Sim.wait(app, "changes.done").tap()
        Sim.wait(app, "screen.chat", 10)
    }

    func test_a3143_terminalOnThisWorkspace() {
        let app = sheet()
        app.buttons["Terminal"].tap()
        Sim.wait(app, "screen.terminal", 10)
    }
}
