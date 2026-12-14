import XCTest

@MainActor
final class A3780MachineMetersTests: XCTestCase {
    func test_a3780_lastSampleInMachinesAndHomeAfterOneExplicitHistoryRead() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-machine-load"])
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || chat.isHittable }
        if !home.isHittable {
            chat.tap()
            Sim.wait(app, "drawer.dashboard").tap()
        }
        let machines = Sim.wait(app, "home.machines")
        for _ in 0..<4 where !machines.isHittable { app.swipeUp() }
        machines.tap()
        let meters = Sim.wait(app, "machines.meters.fixture")
        XCTAssertTrue(meters.label.contains("RAM in use 39%") && !meters.label.contains("CPU estimate"), meters.label)
        let history = Sim.wait(app, "machines.health.fixture.load")
        if !history.isHittable { app.swipeUp() }
        history.tap()
        Sim.wait(app, "machine.load.chart")
        Sim.wait(app, "machines.load.done").tap()
        Sim.until(10, "Sampled CPU and memory from the same observation") {
            meters.label.contains("CPU estimate 22%") && meters.label.contains("RAM in use 50%")
        }
        Sim.shot("machines-load-summary")
        Sim.wait(app, "machines.done").tap()
        Sim.until(10, "Load summary follows the Mac back to Home") {
            machines.label.contains("CPU estimate 22%") && machines.label.contains("RAM in use 50%")
        }
    }
}
