import XCTest

@MainActor
final class A3765DrawerChecksTests: XCTestCase {
    func test_a3765_pendingChecksOfferInspectionOnly() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-checks-pending"])
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || chat.isHittable }
        let menu = home.isHittable ? home : chat
        menu.tap()
        let stages = app.segmentedControls.buttons["Stages"].firstMatch
        XCTAssertTrue(stages.waitForExistence(timeout: 10))
        stages.tap()
        let field = Sim.wait(app, "drawer.search")
        field.tap()
        field.typeText("F1 realtime")
        let button = Sim.wait(app, "drawer.stageAction.fixture/ws-f1")
        XCTAssertTrue(button.label.contains("Checks pending") && button.label.contains("PR #209"), button.label)
        let workspace = Sim.wait(app, "drawer.workspace.fixture.ws-f1")
        XCTAssertTrue(workspace.label.contains("Checks pending"), workspace.label)
        XCTAssertFalse(Sim.element(app, "ship.title").exists)
        Sim.shot("drawer-pending-checks")
        button.tap()
        Sim.until(15, "Ship reads the selected review") { Sim.element(app, "ship.title").label.contains("#209") }
        XCTAssertFalse(Sim.wait(app, "ship.merge").isEnabled)
        XCTAssertFalse(Sim.element(app, "ship.merged").exists)
        Sim.wait(app, "ship.close").tap()
        Sim.until(10, "No navigation away from the original screen") { menu.isHittable }
    }
}
