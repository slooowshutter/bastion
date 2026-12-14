import XCTest

@MainActor
final class A3750UsageDailyTests: XCTestCase {
    func test_a3750_highlightAnAccountCloseOnPeriodChangeAndKeepTheDraft() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-usage-daily"])
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.exists || chat.exists }
        (home.exists ? home : chat).tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        let approval = Sim.wait(app, "approval.allow")
        let composer = Sim.wait(app, "composer.text")
        let draft = "Check daily spend"
        composer.tap()
        app.typeText(draft)
        chat.tap()
        Sim.wait(app, "drawer.settings").tap()
        let usage = Sim.wait(app, "settings.usage")
        for _ in 0..<4 where !usage.isHittable { app.swipeUp() }
        usage.tap()
        let open = Sim.wait(app, "usage.daily.open")
        let total = Sim.element(app, "usage.daily.total")
        XCTAssertFalse(total.exists)
        for _ in 0..<4 where !open.isHittable { app.swipeUp() }
        open.tap()
        Sim.until(10, "All reported prices") { total.exists && total.label.contains("$4.00") }
        let account = Sim.wait(app, "usage.daily.legend.0")
        for _ in 0..<4 where !account.isHittable { app.swipeUp() }
        XCTAssertTrue(account.label.contains("Claude account b") && account.label.contains("$3.00"))
        XCTAssertTrue(Sim.wait(app, "usage.daily.legend.1").label.contains("Claude account c"))
        account.tap()
        Sim.until(10, "Account highlighted") { account.isSelected }
        Sim.wait(app, "usage.daily.chart")
        Sim.wait(app, "usage.daily.detail")
        Sim.shot("usage-daily-account")
        let week = Sim.wait(app, "usage.week")
        for _ in 0..<4 where !week.isHittable { app.swipeDown() }
        week.tap()
        Sim.until(15, "A new period requires a fresh tap") { week.isSelected && open.exists && !total.exists }
        for _ in 0..<4 where !open.isHittable { app.swipeUp() }
        open.tap()
        Sim.until(10, "Weekly report starts with all accounts") {
            total.exists && total.label.contains("$4.00") && account.exists && !account.isSelected
        }
        Sim.wait(app, "usage.done").tap()
        Sim.wait(app, "settings.done").tap()
        Sim.until(15, "The same draft and unanswered approval remain") {
            composer.value as? String == draft && approval.isHittable
        }
    }
}
