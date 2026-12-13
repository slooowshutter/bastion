import XCTest

@MainActor
final class A3136MachinesNavigationTests: XCTestCase {
    private func openMachines(away: Bool) -> XCUIApplication {
        continueAfterFailure = false
        let app = Sim.launch(away ? ["--fixture", "--away-mac"] : ["--fixture"])
        Sim.until(30, "Dashboard or last chat") {
            Sim.element(app, "home.agents").exists || Sim.element(app, "chat.menu").exists
        }
        if !Sim.element(app, "home.agents").exists {
            Sim.wait(app, "chat.menu").tap()
            Sim.wait(app, "drawer.dashboard").tap()
        }
        let card = Sim.wait(app, "home.machines", 10)
        if !card.isHittable { app.swipeUp() }
        card.tap()
        Sim.wait(app, "sheet.machines", 10)
        let home = Sim.wait(app, "machines.row.fixture", 10)
        XCTAssertTrue(home.label.hasPrefix("Home Mac, Connected"), home.label)
        return app
    }

    func test_a3136_openAndCloseMachinesFromDashboard() {
        let app = openMachines(away: false)
        XCTAssertFalse(Sim.element(app, "machines.row.fixture-away").exists)
        Sim.shot("one-machine")
        Sim.wait(app, "machines.done").tap()
        XCTAssertTrue(Sim.element(app, "sheet.machines").waitForNonExistence(timeout: 10))
        Sim.wait(app, "home.machines")
    }

    func test_a3136_awayMacAndItsConnectionProblemAreShown() {
        let app = openMachines(away: true)
        let away = Sim.wait(app, "machines.row.fixture-away", 10)
        XCTAssertTrue(away.label.hasPrefix("Work Mac"), away.label)
        let reason = Sim.wait(app, "host-row.fixture-away.text", 10)
        XCTAssertTrue(reason.label.contains("Can't reach Work Mac"), reason.label)
        Sim.shot("two-machines")
    }
}
