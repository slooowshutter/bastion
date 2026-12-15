import XCTest

@MainActor
final class A3598UsageWaitTests: XCTestCase {
    func test_a3598_cancelDisarmAndArmOneWaitAndReturnToTheSameDraft() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-usage-wait"])
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.exists || chat.exists }
        (home.exists ? home : chat).tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        Sim.wait(app, "approval.allow")
        let composer = Sim.wait(app, "composer.text")
        let draft = "Check the restart choice"
        composer.tap()
        app.typeText(draft)
        chat.tap()
        Sim.wait(app, "drawer.settings").tap()
        let weekly = Sim.wait(app, "settings.accounts.weekly_all")
        weekly.tap()
        let usage = Sim.wait(app, "settings.usage")
        for _ in 0..<4 where !usage.isHittable { app.swipeUp() }
        usage.tap()

        let summary = Sim.wait(app, "usage.wait.summary")
        XCTAssertTrue(summary.label.contains("2 chats") && summary.label.contains("1 automatic restart"), summary.label)
        let details = app.staticTexts.matching(identifier: "usage.wait.detail")
        XCTAssertEqual(details.count, 2)
        let first = details.element(boundBy: 0)
        let second = details.element(boundBy: 1)
        XCTAssertTrue(first.label.contains("Restart scheduled for"), first.label)
        XCTAssertTrue(second.label.contains("Reset time unknown") && second.label.contains("Waits for you"), second.label)
        let toggle = Sim.wait(app, "usage.wait.toggle")
        XCTAssertTrue(toggle.label.contains("Check standings"), toggle.label)
        Sim.shot("usage-waiting-chats")
        func request(_ action: String) -> XCUIElement {
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
            let confirm = app.alerts.buttons[action].firstMatch
            XCTAssertTrue(confirm.waitForExistence(timeout: 10))
            for name in ["Home Mac", "Check standings"] {
                XCTAssertTrue(app.alerts.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch.exists)
            }
            return confirm
        }
        _ = request("Wait for me")
        app.alerts.buttons["Cancel"].firstMatch.tap()
        Sim.until(10, "Cancel leaves the restart scheduled") {
            toggle.isEnabled && toggle.isHittable && first.label.contains("Restart scheduled for")
        }
        request("Wait for me").tap()
        Sim.until(10, "Only the selected chat loses its scheduled restart") {
            toggle.isEnabled && first.label.contains("Waits for you") && second.label.contains("Reset time unknown")
        }
        request("Restart automatically").tap()
        Sim.until(10, "The Mac confirms one scheduled restart again") {
            toggle.isEnabled && first.label.contains("Restart scheduled for") && second.label.contains("Waits for you")
        }
        Sim.wait(app, "usage.done").tap()
        Sim.until(10, "Settings still prefers Week") { weekly.isSelected }
        Sim.wait(app, "settings.done").tap()
        Sim.until(15, "The same draft and unanswered approval remain") {
            composer.value as? String == draft && Sim.element(app, "approval.allow").isHittable
        }
    }
}
