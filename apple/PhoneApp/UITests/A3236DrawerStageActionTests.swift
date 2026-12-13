import XCTest

@MainActor
final class A3236DrawerStageActionTests: XCTestCase {
    func test_a3236_reviewAndMergeOpenShipWithoutSubmitting() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture"])
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || chat.isHittable }
        let menu = home.isHittable ? home : chat
        menu.tap()
        let stages = app.segmentedControls.buttons["Stages"].firstMatch
        XCTAssertTrue(stages.waitForExistence(timeout: 10))
        stages.tap()
        let field = Sim.wait(app, "drawer.search")

        func action(_ query: String, _ id: String, _ label: String) -> XCUIElement {
            if Sim.element(app, "drawer.clear").exists { Sim.wait(app, "drawer.clear").tap() }
            field.tap()
            field.typeText(query)
            let button = Sim.wait(app, "drawer.stageAction.fixture/\(id)")
            XCTAssertTrue(button.label.contains(label), button.label)
            XCTAssertTrue(button.label.contains("Home Mac"), button.label)
            return button
        }

        let review = action("Admin charts", "ws-admin", "PR #212")
        Sim.shot("drawer-review-action")
        review.tap()
        Sim.until(15, "Ship reads the selected review") { Sim.element(app, "ship.title").label.contains("#212") }
        Sim.wait(app, "ship.close").tap()
        menu.tap()

        _ = action("Group image sizes", "ws-images", "Create PR")
        let merge = action("glossary", "ws-glossary", "Merge")
        merge.tap()
        Sim.wait(app, "ship.merge")
        XCTAssertFalse(Sim.element(app, "ship.merged").exists)
        XCTAssertFalse(Sim.element(app, "sheet.archive").exists)
        Sim.wait(app, "ship.close").tap()
        Sim.until(10, "No navigation away from the original screen") { menu.isHittable }
    }
}
