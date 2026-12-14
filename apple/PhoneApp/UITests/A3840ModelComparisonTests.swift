import XCTest

@MainActor
final class A3840ModelComparisonTests: XCTestCase {
    func test_a3840_compareOnlyAllModelsAndHideOldResultOnPeriodChange() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-model-change"])
        let home = Sim.element(app, "home.menu")
        let menu = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || menu.isHittable }
        (home.isHittable ? home : menu).tap()
        Sim.wait(app, "drawer.settings").tap()
        func show(_ id: String) -> XCUIElement {
            let item = Sim.wait(app, id)
            for _ in 0..<4 where !item.isHittable {
                if item.frame.midY < app.frame.midY { app.swipeDown() } else { app.swipeUp() }
            }
            XCTAssertTrue(item.isHittable)
            return item
        }
        show("settings.usage").tap()
        show("usage.models").tap()
        let compare = show("usage.models.compare")
        let change = Sim.element(app, "usage.models.change")
        XCTAssertTrue(compare.label.contains("yesterday"), compare.label)
        XCTAssertFalse(change.exists)
        compare.tap()
        let today = show("usage.models.change").label
        XCTAssertTrue(today.contains("20") && today.contains("yesterday"), today)
        Sim.shot("iphone-model-spend-change")
        show("usage.models.row.0").tap()
        Sim.until(10, "Per-model prices have no global comparison") { !compare.exists && !change.exists }
        show("usage.models.row.0").tap()
        Sim.until(10, "Returning to the total waits for another tap") { compare.exists && !change.exists }
        show("usage.models.compare").tap()
        Sim.wait(app, "usage.models.change")
        let week = show("usage.week")
        week.tap()
        Sim.until(10, "Week has its own comparison") {
            week.isSelected && !change.exists && compare.exists && compare.label.contains("last week")
        }
        show("usage.models.compare").tap()
        let weekly = show("usage.models.change").label
        XCTAssertTrue(weekly.contains("100") && weekly.contains("last week"), weekly)
        Sim.wait(app, "usage.done").tap()
        Sim.wait(app, "sheet.settings")
    }
}
