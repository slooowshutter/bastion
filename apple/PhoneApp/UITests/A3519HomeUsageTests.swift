import XCTest

@MainActor
final class A3519HomeUsageTests: XCTestCase {
    func test_a3519_remainingUsageOpensSettingsAndWeekKeepsTheOriginalMeters() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture"])
        let home = Sim.element(app, "screen.home")
        let menu = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.exists || menu.exists }
        if !home.exists {
            menu.tap()
            Sim.wait(app, "drawer.dashboard").tap()
        }
        let session = Sim.wait(app, "home.usage.window")
        for _ in 0..<4 where !session.isHittable { app.swipeUp() }
        XCTAssertTrue(session.label.contains("79% left"))
        XCTAssertTrue(session.label.contains("21% used"))
        XCTAssertTrue(session.label.contains("Resets"))
        Sim.shot("home-remaining")
        session.tap()
        Sim.wait(app, "settings.accounts.weekly_all")
        Sim.wait(app, "settings.done").tap()
        Sim.wait(app, "home.usage.weekly_all").tap()
        Sim.until(10, "weekly reading first") {
            let first = Sim.element(app, "home.usage.window").label
            return first.contains("38% used") && first.contains("62% left")
        }
    }
}
