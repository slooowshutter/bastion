import XCTest

@MainActor
final class A3632MachineLatencyTests: XCTestCase {
    func test_a3632_onlyTheConnectedMacReportsItsRoundTrip() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture"])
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
        let row = Sim.wait(app, "machines.row.fixture")
        Sim.until(30, "Existing connection reports a measured round trip") {
            row.label.hasPrefix("Home Mac, Connected") && row.label.contains("Round trip") && row.label.contains("millisecond")
        }
        XCTAssertFalse(row.label.contains("Tailscale"))
        Sim.shot("machines-round-trip")
        Sim.wait(app, "machines.done").tap()
        Sim.wait(app, "home.agents")
    }
}
