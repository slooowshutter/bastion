import XCTest

@MainActor
final class A3710MachineFactsTests: XCTestCase {
    func test_a3710_checkAndRefreshTheSelectedMacWithoutStartingLoadHistory() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-machine-facts"])
        let home = Sim.element(app, "home.agents")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.exists || chat.exists }
        if !home.exists {
            chat.tap()
            Sim.wait(app, "drawer.dashboard").tap()
        }
        let machines = Sim.wait(app, "home.machines")
        for _ in 0..<4 where !machines.isHittable { app.swipeUp() }
        machines.tap()
        let check = Sim.wait(app, "machines.health.fixture.facts")
        XCTAssertTrue(check.label.contains("Check Mac details for Home Mac"))
        if !check.isHittable { app.swipeUp() }
        check.tap()
        XCTAssertEqual(Sim.wait(app, "machines.facts.name").label, "Home Mac")
        XCTAssertTrue(Sim.wait(app, "machines.facts.hardware").label.contains("Apple M1 Pro"))
        XCTAssertEqual(Sim.wait(app, "machines.facts.system").label, "macOS 15.5")
        XCTAssertEqual(Sim.wait(app, "machines.facts.engine").label, "Engine 1.2.3")
        let power = Sim.wait(app, "machines.facts.power")
        XCTAssertTrue(power.label.contains("On battery"))
        XCTAssertTrue(power.label.contains("62%"))
        XCTAssertTrue(power.label.contains("Plug it in"))
        XCTAssertTrue(Sim.wait(app, "machines.facts.measured").label.contains("Measured"))
        XCTAssertFalse(Sim.element(app, "machine.load.chart").exists)
        Sim.shot("machine-facts")
        Sim.wait(app, "machines.facts.refresh").tap()
        Sim.until(10, "A new power reading replaces the old warning") {
            power.exists && power.label.contains("Plugged in") && !power.label.contains("Plug it in")
        }
        Sim.wait(app, "machines.facts.done").tap()
        XCTAssertEqual(Sim.wait(app, "machines.health.fixture.keepAwake").value as? String, "Off")
        Sim.wait(app, "machines.health.fixture.load")
        Sim.wait(app, "machines.health.fixture.restart")
    }
}
