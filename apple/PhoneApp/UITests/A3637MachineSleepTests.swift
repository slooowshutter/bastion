import XCTest

@MainActor
final class A3637MachineSleepTests: XCTestCase {
    func test_a3637_fixtureShowsTheRiskUntilItsHostConfirmsKeepAwake() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-machine-sleep"])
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
        let menu = Sim.wait(app, "machines.health.fixture.keepAwake")
        let hold = Sim.wait(app, "machines.health.fixture.keepAwake.hold")
        XCTAssertTrue(hold.label.contains("Warning. Can sleep while 3 agents work"), hold.label)
        XCTAssertEqual(menu.value as? String, "Off")
        Sim.shot("machines-sleep-warning")
        menu.tap()
        let during = app.buttons["While work runs"].firstMatch
        XCTAssertTrue(during.waitForExistence(timeout: 10))
        during.tap()
        Sim.until(15, "The fixture confirmed a sleep hold") {
            hold.exists && hold.label == "Kept awake while work runs" && menu.value as? String == "While work runs"
        }
        Sim.wait(app, "machines.health.fixture.restart")
        Sim.wait(app, "machines.done").tap()
        Sim.wait(app, "home.agents")
    }
}
