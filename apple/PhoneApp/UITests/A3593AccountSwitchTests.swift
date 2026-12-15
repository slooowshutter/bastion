import XCTest

@MainActor
final class A3593AccountSwitchTests: XCTestCase {
    func test_a3593_onlyAConfirmedSwitchChangesThePolicyAndKeepsTheDraftOrderAndPeriod() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-account-priority"])
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.exists || chat.exists }
        (home.exists ? home : chat).tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        Sim.wait(app, "approval.allow")
        let composer = Sim.wait(app, "composer.text")
        let draft = "Check the account order"
        composer.tap()
        app.typeText(draft)
        chat.tap()
        Sim.wait(app, "drawer.settings").tap()
        let weekly = Sim.wait(app, "settings.accounts.weekly_all")
        weekly.tap()
        let usage = Sim.wait(app, "settings.usage")
        for _ in 0..<4 where !usage.isHittable { app.swipeUp() }
        usage.tap()
        let period = Sim.wait(app, "usage.week")
        if !period.isHittable { app.swipeUp() }
        period.tap()
        let toggle = Sim.wait(app, "usage.switch.toggle")
        for _ in 0..<4 where !toggle.isHittable { app.swipeUp() }
        let order = Sim.wait(app, "usage.switch.order")
        let original = order.label
        XCTAssertTrue(original.contains("Personal") && original.contains("Claude account b, then Claude account c"), original)
        func request(_ action: String) -> XCUIElement {
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
            let confirm = app.alerts.buttons[action].firstMatch
            XCTAssertTrue(confirm.waitForExistence(timeout: 10))
            for name in ["Home Mac", "Personal", "Claude account b", "Claude account c"] {
                XCTAssertTrue(app.alerts.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch.exists)
            }
            return confirm
        }
        _ = request("Switch manually")
        app.alerts.buttons["Cancel"].firstMatch.tap()
        Sim.until(10, "Cancel keeps the switch enabled") { toggle.isEnabled && toggle.isHittable }
        request("Switch manually").tap()
        Sim.until(10, "The Mac confirms manual switching without a new order") {
            toggle.isEnabled && toggle.isHittable && order.label == original && period.isSelected
        }
        Sim.shot("usage-account-switch")
        _ = request("Switch automatically")
        app.alerts.buttons["Cancel"].firstMatch.tap()
        Sim.wait(app, "usage.done").tap()
        Sim.until(10, "Settings still prefers Week") { weekly.isSelected }
        Sim.wait(app, "settings.done").tap()
        Sim.until(15, "The same draft and unanswered approval remain") {
            composer.value as? String == draft && Sim.element(app, "approval.allow").isHittable
        }
    }
}
