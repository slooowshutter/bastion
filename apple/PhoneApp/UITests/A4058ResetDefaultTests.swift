import XCTest

@MainActor
final class A4058ResetDefaultTests: XCTestCase {
    func test_a4058_onlyAConfirmedDefaultChangesAndBothWaitingChatsKeepTheirOwnChoices() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-usage-wait", "--fixture-reset-default"])
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.exists || chat.exists }
        (home.exists ? home : chat).tap()
        Sim.wait(app, "drawer.settings").tap()
        let usage = Sim.wait(app, "settings.usage")
        for _ in 0..<4 where !usage.isHittable { app.swipeUp() }
        usage.tap()

        let summary = Sim.wait(app, "usage.wait.summary")
        let details = app.staticTexts.matching(identifier: "usage.wait.detail")
        func checkWaits() {
            XCTAssertTrue(summary.label.contains("2 chats") && summary.label.contains("1 automatic restart"))
            XCTAssertEqual(details.count, 2)
            XCTAssertTrue(details.element(boundBy: 0).label.contains("Restart scheduled for"))
            XCTAssertTrue(details.element(boundBy: 1).label.contains("Waits for you"))
        }
        checkWaits()
        let toggle = Sim.wait(app, "usage.reset.toggle")
        func request(_ action: String) -> XCUIElement {
            for _ in 0..<4 where !toggle.isHittable { app.swipeUp() }
            XCTAssertTrue(toggle.label.contains("Personal") && toggle.label.contains("Home Mac"))
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
            let confirm = app.alerts.buttons[action].firstMatch
            XCTAssertTrue(confirm.waitForExistence(timeout: 10))
            for name in ["Home Mac", "Personal"] {
                XCTAssertTrue(app.alerts.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch.exists)
            }
            return confirm
        }

        let off = "Turn off automatic restarts"
        _ = request(off)
        app.alerts.buttons["Cancel"].firstMatch.tap()
        Sim.until(10, "Cancel keeps the organization's original default") { toggle.isEnabled && toggle.value as? String == "1" }
        request(off).tap()
        Sim.until(10, "The Mac confirms the new off default") { toggle.isEnabled && toggle.value as? String == "0" }
        checkWaits()
        request("Turn on automatic restarts").tap()
        Sim.until(10, "The Mac confirms the new on default") { toggle.isEnabled && toggle.value as? String == "1" }
        checkWaits()
        Sim.shot("usage-restart-default")
        Sim.wait(app, "usage.done").tap()
        Sim.wait(app, "settings.done").tap()
    }
}
