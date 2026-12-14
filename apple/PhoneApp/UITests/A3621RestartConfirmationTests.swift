import XCTest

@MainActor
final class A3621RestartConfirmationTests: XCTestCase {
    func test_a3621_onlyTheUpdatedWaitConfirmsAndClosingUsageDropsTheResult() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-usage-wait"])
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.exists || chat.exists }
        (home.exists ? home : chat).tap()
        Sim.wait(app, "drawer.settings").tap()
        func openUsage() {
            let usage = Sim.wait(app, "settings.usage")
            for _ in 0..<4 where !usage.isHittable { app.swipeUp() }
            usage.tap()
            Sim.wait(app, "usage.wait.summary")
        }
        openUsage()
        let feedback = app.staticTexts.matching(identifier: "usage.wait.confirmed")
        let toggle = Sim.wait(app, "usage.wait.toggle")
        XCTAssertTrue(toggle.label.contains("Check standings"))
        func change(_ title: String) {
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
            let choice = app.alerts.buttons[title].firstMatch
            XCTAssertTrue(choice.waitForExistence(timeout: 10))
            choice.tap()
        }
        change("Wait for me")
        Sim.until(10, "The stream confirms that Check standings waits for its owner") {
            feedback.count == 1 && feedback.firstMatch.label.contains("Check standings") &&
                feedback.firstMatch.label.contains("waits for you")
        }
        change("Restart automatically")
        Sim.until(10, "The actual restart time replaces the manual setting") {
            feedback.count == 1 && feedback.firstMatch.label.contains("Check standings") &&
                feedback.firstMatch.label.contains("restart scheduled for")
        }
        Sim.shot("usage-restart-confirmed")
        Sim.wait(app, "usage.done").tap()
        openUsage()
        XCTAssertEqual(feedback.count, 0)
    }
}
