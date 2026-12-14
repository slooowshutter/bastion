import XCTest

@MainActor
final class A3646HomeLimitsTests: XCTestCase {
    func test_a3646_todayNamesTheMacAndUsageShowsARealWeeklyReset() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture"])
        let home = Sim.element(app, "screen.home")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.exists || chat.exists }
        if !home.exists {
            chat.tap()
            Sim.wait(app, "drawer.dashboard").tap()
        }
        let price = Sim.wait(app, "home.usage.today")
        for _ in 0..<5 where !price.isHittable { app.swipeUp() }
        XCTAssertTrue(price.label.contains("Today on this Mac") && price.label.contains("No cost reported through"), price.label)
        XCTAssertFalse(price.label.contains("$0"))
        Sim.wait(app, "home.usage.weekly_all").tap()
        Sim.until(10, "Week on Home") { Sim.element(app, "home.usage.window").label.contains("38% used") }
        Sim.shot("home-reported-cost")
        Sim.wait(app, "home.usage.settings").tap()
        let usage = Sim.wait(app, "settings.usage")
        for _ in 0..<4 where !usage.isHittable { app.swipeUp() }
        usage.tap()
        let line = Sim.wait(app, "usage.accounts.week")
        XCTAssertTrue(line.label.contains("Claude account b") && line.label.contains("Personal"), line.label)
        XCTAssertTrue(line.label.contains("62% left") && line.label.contains("Resets"), line.label)
        Sim.wait(app, "usage.accounts.weekly_all").tap()
        Sim.until(10, "Weekly sentence agrees with the selected meter") {
            Sim.element(app, "usage.accounts.window").label.contains("62% left") && line.label.contains("62% left")
        }
        Sim.shot("usage-weekly-balance")
        Sim.wait(app, "usage.done").tap()
        Sim.wait(app, "sheet.settings")
    }
}
