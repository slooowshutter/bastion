import XCTest

@MainActor
final class A3576ModelSpendTests: XCTestCase {
    func test_a3576_newModelSpendUsesTheSamePeriodAndNeverPricesUnreportedTokens() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture"])
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.exists || chat.exists }
        (home.exists ? home : chat).tap()
        Sim.wait(app, "drawer.settings").tap()
        let usage = Sim.wait(app, "settings.usage")
        if !usage.isHittable { app.swipeUp() }
        usage.tap()
        Sim.wait(app, "sheet.usage")
        let models = Sim.wait(app, "usage.models")
        let empty = Sim.element(app, "usage.models.empty")
        XCTAssertFalse(empty.exists)
        if !models.isHittable { app.swipeUp() }
        models.tap()
        XCTAssertTrue(empty.waitForExistence(timeout: 10))
        XCTAssertFalse(Sim.element(app, "usage.models.amount").exists)
        let week = Sim.wait(app, "usage.week")
        week.tap()
        Sim.until(10, "The model section stays open for this week") { week.isSelected && empty.exists }
        Sim.wait(app, "usage.refresh").tap()
        Sim.until(10, "The same period after refresh") { week.isSelected && empty.exists }
        models.tap()
        Sim.until(10, "Model details closed") { !empty.exists && week.isSelected }
        Sim.wait(app, "usage.done").tap()
        Sim.wait(app, "sheet.settings")
        Sim.wait(app, "settings.done").tap()
    }
}
