import XCTest

@MainActor
final class A3184FixtureUsageUITests: XCTestCase {
    func test_a3184_dashboardSettingsAndUsageShowTheSameReadings() {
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
        let session = Sim.wait(app, "home.usage.window")
        XCTAssertTrue(session.label.contains("21%") && session.label.contains("Resets"))
        settings.tap()
        let week = Sim.wait(app, "settings.accounts.weekly_all")
        week.tap()
        Sim.until(10, "The selected weekly meter is first") {
            Sim.element(app, "settings.accounts.window").label.contains("38%")
        }
        Sim.shot("fixture-settings-usage")
        let usage = Sim.wait(app, "settings.usage")
        if !usage.isHittable { app.swipeUp() }
        usage.tap()
        let meter = Sim.wait(app, "usage.accounts.window")
        XCTAssertTrue(meter.label.contains("21%"))
        Sim.wait(app, "usage.period")
        Sim.shot("fixture-usage")
        Sim.wait(app, "usage.done").tap()
        Sim.until(15, "Settings remembers Week") {
            week.isSelected && Sim.element(app, "settings.accounts.window").label.contains("38%")
        }
    }
}
