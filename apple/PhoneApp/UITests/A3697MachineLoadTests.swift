import XCTest

@MainActor
final class A3697MachineLoadTests: XCTestCase {
    func test_a3697_readPageAndRefreshTheSelectedMac() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-machine-load"])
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
        let control = Sim.wait(app, "machines.health.fixture.load")
        XCTAssertTrue(control.label.contains("Home Mac"))
        if !control.isHittable { app.swipeUp() }
        control.tap()
        XCTAssertEqual(Sim.wait(app, "machines.load.name").label, "Home Mac")
        let chart = Sim.wait(app, "machine.load.chart")
        XCTAssertTrue((chart.value as? String)?.contains("400 processes") == true)
        let earlier = Sim.wait(app, "machine.load.earlier")
        let later = Sim.wait(app, "machine.load.later")
        XCTAssertTrue(earlier.isEnabled)
        XCTAssertFalse(later.isEnabled)
        earlier.tap()
        Sim.until(10, "The preceding hour has one real observation") {
            later.isEnabled && (chart.value as? String)?.contains("421 processes") == true
        }
        later.tap()
        Sim.wait(app, "machine.load.day").tap()
        Sim.until(10, "The day covers the entire fixture") { !earlier.isEnabled && !later.isEnabled }
        Sim.shot("machine-load")
        Sim.wait(app, "machines.load.refresh").tap()
        Sim.until(10, "Refresh returns to a new hour") { earlier.isEnabled && !later.isEnabled }
        Sim.wait(app, "machines.load.done").tap()
        XCTAssertEqual(Sim.wait(app, "machines.health.fixture.keepAwake").value as? String, "Off")
        Sim.wait(app, "machines.health.fixture.restart")
    }
}
