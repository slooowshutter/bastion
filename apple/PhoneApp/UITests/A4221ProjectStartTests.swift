import XCTest

@MainActor
final class A4221ProjectStartTests: XCTestCase {
    func test_a4221_projectOnlyActionYieldsToSearchAndOpensOneCancellableSetup() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--setup-failed"])
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.exists || chat.exists }
        (home.exists ? home : chat).tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        let composer = Sim.wait(app, "composer.attach")
        Sim.until(15, "Live chat") { composer.isEnabled && composer.isHittable }
        chat.tap()
        let start = Sim.element(app, "rail.project.new")
        Sim.wait(app, "drawer.rail")
        XCTAssertFalse(start.exists)
        Sim.wait(app, "drawer.rail").tap()
        let original = Sim.wait(app, "rail.project.fixture.proj-fixture")
        XCTAssertFalse(start.exists)
        original.tap()
        XCTAssertTrue(Sim.wait(app, "rail.project.new").label.contains("New workspace in bastion"))
        Sim.wait(app, "drawer.search").tap()
        app.typeText("badge cop")
        Sim.wait(app, "drawer.result.fixture.ws-tie.tab-badge")
        XCTAssertFalse(start.exists)
        Sim.wait(app, "drawer.clear").tap()
        Sim.wait(app, "rail.project.new")
        Sim.wait(app, "rail.project.fixture.proj-fitfight").tap()
        Sim.until(10, "Project and Mac selected") {
            start.isHittable && start.label.contains("fitfight") && start.label.contains("Home Mac")
        }
        start.tap()
        XCTAssertTrue(Sim.wait(app, "newWorkspace.target").label.contains("fitfight"))
        XCTAssertFalse(Sim.wait(app, "newWorkspace.create").isEnabled)
        Sim.wait(app, "newWorkspace.close").tap()
        Sim.until(15, "One cancellation returns to the original chat") {
            let title = Sim.element(app, "chat.title")
            return title.isHittable && title.label.contains("Standings tie-break")
        }
        XCTAssertFalse(Sim.element(app, "newWorkspace.target").exists)
    }
}
