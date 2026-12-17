import XCTest

@MainActor
final class A4517WorkspaceMachineTests: XCTestCase {
    func test_a4517_chooseAWorkspaceMacAndStillRequireAnExplicitProject() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-tool-comparison"])
        func drawer() {
            let home = Sim.element(app, "home.menu")
            let chat = Sim.element(app, "chat.menu")
            func visible(_ item: XCUIElement) -> Bool {
                item.exists && !item.frame.isEmpty && app.frame.intersects(item.frame) && item.isHittable
            }
            Sim.until(30, "Dashboard or last chat") { visible(home) || visible(chat) }
            (visible(home) ? home : chat).tap()
        }
        drawer()
        Sim.wait(app, "drawer.machines").tap()
        Sim.wait(app, "machines.newOn.fixture-away")
        let choose = Sim.wait(app, "machines.newOn.fixture")
        XCTAssertTrue(choose.label.contains("Home Mac"), choose.label)
        choose.tap()
        let preferred = Sim.wait(app, "machines.newOn.preferred")
        XCTAssertTrue(preferred.label.contains("Home Mac"), preferred.label)
        Sim.wait(app, "machines.newOn.automatic").tap()
        Sim.wait(app, "machines.newOn.fixture").tap()
        Sim.wait(app, "machines.newOn.preferred")
        Sim.wait(app, "machines.done").tap()
        XCTAssertTrue(Sim.element(app, "sheet.machines").waitForNonExistence(timeout: 10))
        drawer()
        Sim.wait(app, "drawer.newWorkspace").tap()
        Sim.wait(app, "newWorkspace.withMessage").tap()
        let filter = Sim.wait(app, "newWorkspace.runsOn")
        let target = Sim.wait(app, "newWorkspace.target")
        Sim.until(10, "Home Mac appears as a filter without starting a project") {
            filter.label.contains("Home Mac") && target.label.contains("Choose a project on Home Mac")
        }
        XCTAssertFalse(Sim.wait(app, "newWorkspace.create").isEnabled)
        filter.tap()
        let all = app.buttons["All Macs"]
        Sim.until(10, "All Macs is available") { all.isHittable }
        all.tap()
        Sim.until(10, "Clearing the filter leaves the project unselected") { target.label.contains("Choose a project and Mac") }
    }
}
