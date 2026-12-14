import XCTest

@MainActor
final class A3980AgentElapsedTests: XCTestCase {
    func test_a3980_currentTurnTimeAdvancesWithoutLeavingDetails() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-running-review", "--fixture-turn-clock"])
        let agents = Sim.element(app, "home.agents")
        let menu = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { agents.isHittable || menu.isHittable }
        if !agents.isHittable {
            menu.tap()
            Sim.wait(app, "drawer.dashboard").tap()
        }
        Sim.wait(app, "home.agents").tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        search.tap()
        search.typeText("review before merge")
        let row = Sim.wait(app, "agent.fixture/ws-tie.tab-review")
        XCTAssertTrue(row.label.contains("Current turn") && row.label.contains("Includes waits"), row.label)
        Sim.wait(app, "inspect.agent.fixture/ws-tie.tab-review").tap()
        let elapsed = Sim.wait(app, "inspect.elapsed")
        let first = elapsed.label
        XCTAssertTrue(first.contains("Current turn") && first.contains("Includes waits"), first)
        Sim.until(12, "Only the running duration changes") { elapsed.exists && elapsed.label != first }
        XCTAssertEqual(Sim.wait(app, "inspect.title").label, "Review before merge")
        Sim.wait(app, "agent.stop.fixture/ws-tie.tab-review")
        XCTAssertFalse(Sim.element(app, "agent.stop.confirm").exists)
        Sim.shot("iphone-agent-turn-elapsed")
    }
}
