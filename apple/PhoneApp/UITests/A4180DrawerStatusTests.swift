import XCTest

@MainActor
final class A4180DrawerStatusTests: XCTestCase {
    func test_a4180_defaultStatusOpensReviewWithoutPublishingOrMerging() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-checks-pending"])
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || chat.isHittable }
        let menu = home.isHittable ? home : chat
        func inspect(_ query: String, _ id: String, _ label: String) {
            menu.tap()
            let field = Sim.wait(app, "drawer.search")
            XCTAssertTrue(app.segmentedControls.buttons["Status"].firstMatch.isSelected)
            field.tap()
            field.typeText(query)
            let button = Sim.wait(app, "drawer.stageAction.fixture/" + id)
            XCTAssertTrue(button.label.contains(label), button.label)
            XCTAssertTrue(Sim.element(app, "drawer.workspace.fixture." + id).exists)
            XCTAssertFalse(Sim.element(app, "ship.title").exists)
            button.tap()
        }
        func close() {
            XCTAssertFalse(Sim.element(app, "ship.merged").exists)
            XCTAssertFalse(Sim.element(app, "sheet.archive").exists)
            Sim.wait(app, "ship.close").tap()
            Sim.until(10, "Returned to the same screen") { menu.isHittable }
        }
        inspect("Group image sizes", "ws-images", "Create PR")
        Sim.wait(app, "ship.create")
        XCTAssertFalse(Sim.element(app, "ship.form").exists)
        close()
        inspect("glossary", "ws-glossary", "Merge")
        Sim.until(15, "Correct merge target") { Sim.element(app, "ship.title").label.contains("#205") }
        Sim.wait(app, "ship.merge")
        close()
        inspect("F1 realtime", "ws-f1", "Checks pending")
        Sim.until(15, "Correct pending review") { Sim.element(app, "ship.title").label.contains("#209") }
        XCTAssertFalse(Sim.wait(app, "ship.merge").isEnabled)
        close()
    }
}
