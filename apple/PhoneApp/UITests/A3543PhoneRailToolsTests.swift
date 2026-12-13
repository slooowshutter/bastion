import XCTest

@MainActor
final class A3543PhoneRailToolsTests: XCTestCase {
    private func ready() -> XCUIApplication {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--setup-failed"])
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.exists || chat.exists }
        (home.exists ? home : chat).tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        let composer = Sim.wait(app, "composer.attach")
        Sim.until(15, "Live chat") { composer.isEnabled && composer.isHittable }
        reveal(app)
        return app
    }

    private func reveal(_ app: XCUIApplication) {
        Sim.wait(app, "chat.menu").tap()
        Sim.wait(app, "drawer.rail").tap()
        Sim.wait(app, "rail.home")
    }

    func test_a3543_projectSelectionFollowsThePanelAndCancelKeepsTheOriginalChat() {
        let app = ready()
        let first = Sim.wait(app, "rail.project.fixture.proj-fixture")
        let second = Sim.wait(app, "rail.project.fixture.proj-fitfight")
        let start = Sim.wait(app, "rail.new")
        XCTAssertTrue(first.isSelected)
        XCTAssertTrue(start.label.contains("bastion"))
        second.tap()
        Sim.until(10, "New workspace follows the selected project") {
            second.isSelected && !first.isSelected && start.isHittable && start.label.contains("fitfight")
        }
        XCTAssertTrue(Sim.wait(app, "rail.title").label.contains("fitfight"))
        Sim.shot("rail-fitfight")
        Sim.wait(app, "rail.back").tap()
        Sim.until(10, "Back to the current chat's project") { first.isSelected && !second.isSelected }
        second.tap()
        Sim.wait(app, "rail.back")
        start.tap()
        let project = Sim.wait(app, "newWorkspace.target")
        XCTAssertTrue(project.label.contains("fitfight") && project.label.contains("Home Mac"), project.label)
        XCTAssertFalse(Sim.wait(app, "newWorkspace.create").isEnabled)
        Sim.wait(app, "newWorkspace.close").tap()
        Sim.until(15, "Cancel returns to the original chat") {
            let title = Sim.element(app, "chat.title")
            return title.isHittable && title.label.contains("Standings tie-break")
        }
        XCTAssertFalse(start.exists)
    }

    func test_a3543_machineStatusAndOwnerReadingOpenTheExistingSheets() {
        let app = ready()
        let mac = Sim.wait(app, "rail.machines")
        XCTAssertTrue(mac.label.contains("Home Mac") && mac.label.contains("Connected"), mac.label)
        mac.tap()
        Sim.wait(app, "machines.row.fixture")
        Sim.wait(app, "machines.done").tap()
        Sim.until(10, "Machines returns to chat") { Sim.element(app, "chat.menu").isHittable }
        reveal(app)
        let settings = Sim.wait(app, "rail.settings")
        Sim.until(15, "Owner and five-hour reading") {
            settings.label.contains("Claude account b") && settings.label.contains("21 percent of the 5-hour window used")
        }
        Sim.shot("rail-usage")
        settings.tap()
        Sim.wait(app, "settings.accounts.weekly_all")
        Sim.wait(app, "settings.done").tap()
        Sim.until(10, "Settings returns to chat") { Sim.element(app, "chat.menu").isHittable }
    }
}
