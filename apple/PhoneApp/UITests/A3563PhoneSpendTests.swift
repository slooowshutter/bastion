import XCTest

@MainActor
final class A3563PhoneSpendTests: XCTestCase {
    func test_a3563_expandCompareAndCollapse() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture"])
        let home = Sim.element(app, "screen.home")
        Sim.until(30, "Home or last chat") { home.exists || Sim.element(app, "chat.menu").exists }
        if !home.exists {
            Sim.wait(app, "chat.menu").tap()
            Sim.wait(app, "drawer.dashboard").tap()
        }
        let spend = Sim.wait(app, "home.spend")
        let amounts = Sim.element(app, "home.spend.amounts")
        XCTAssertFalse(amounts.exists)
        for _ in 0..<4 where !spend.isHittable { app.swipeUp() }
        spend.tap()
        let picker = Sim.wait(app, "home.spend.period")
        let week = picker.buttons["This week"]
        for _ in 0..<3 where !week.isHittable { app.swipeUp() }
        XCTAssertTrue(amounts.waitForExistence(timeout: 10))
        week.tap()
        Sim.until(10, "report for the selected week") { week.isSelected && amounts.exists }
        for _ in 0..<3 where !spend.isHittable { app.swipeDown() }
        spend.tap()
        Sim.until(10, "spend is hidden again") { !amounts.exists && !picker.exists }
    }
}
