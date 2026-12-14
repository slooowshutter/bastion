import XCTest

@MainActor
final class A3859PhoneRailHomeTests: XCTestCase {
    private func ready(draft: String? = nil) -> XCUIApplication {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--setup-failed"])
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.exists || chat.exists }
        (home.exists ? home : chat).tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        let field = Sim.wait(app, "composer.text")
        Sim.until(15, "Chat is ready") { field.isEnabled && field.isHittable }
        if let draft {
            field.tap()
            app.typeText(draft)
        }
        Sim.wait(app, "chat.menu").tap()
        Sim.wait(app, "drawer.rail").tap()
        Sim.wait(app, "rail.home").tap()
        Sim.wait(app, "rail.home.panel")
        XCTAssertTrue(Sim.wait(app, "rail.home").isSelected)
        XCTAssertFalse(Sim.element(app, "drawer.search").exists)
        return app
    }

    func test_a3859_backKeepsComposerAndOnlyDashboardOpensFullHome() {
        let draft = "Keep this draft"
        let app = ready(draft: draft)
        XCTAssertTrue(Sim.wait(app, "rail.home.session.window").label.contains("21%"))
        XCTAssertTrue(Sim.wait(app, "rail.home.weekly_all.window").label.contains("38%"))
        Sim.shot("rail-home")
        Sim.wait(app, "rail.back").tap()
        Sim.until(10, "Back leaves only the rail") {
            !Sim.element(app, "rail.home.panel").exists && Sim.element(app, "rail.home").isHittable
        }
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.35)).tap()
        Sim.until(10, "Returning to the composer retains its draft") {
            let field = Sim.element(app, "composer.text")
            return field.isHittable && field.value as? String == draft
        }
        Sim.wait(app, "chat.menu").tap()
        Sim.wait(app, "drawer.rail").tap()
        Sim.wait(app, "rail.project.fixture.proj-fixture").tap()
        Sim.wait(app, "rail.title")
        Sim.wait(app, "rail.home").tap()
        Sim.wait(app, "rail.home.dashboard").tap()
        Sim.wait(app, "home.menu")
        XCTAssertFalse(Sim.element(app, "rail.home.panel").exists)
    }

    func test_a3859_machineRowLeadsToMachinesAndBackToTheOriginalChat() {
        let app = ready()
        let mac = Sim.wait(app, "rail.home.machine.fixture")
        if !mac.isHittable { Sim.wait(app, "rail.home.dashboard").swipeUp() }
        Sim.until(10, "Home Mac is visible") { mac.isHittable }
        XCTAssertTrue(mac.label.contains("Home Mac"))
        mac.tap()
        Sim.wait(app, "machines.row.fixture")
        Sim.wait(app, "machines.done").tap()
        Sim.until(10, "Machines returns to chat") { Sim.element(app, "chat.menu").isHittable }
        XCTAssertFalse(Sim.element(app, "rail.home.panel").exists)
    }
}
