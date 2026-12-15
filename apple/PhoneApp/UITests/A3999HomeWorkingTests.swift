import XCTest

@MainActor final class A3999HomeWorkingTests: XCTestCase {
    func test_a3999_workingCountOpensOnlyRunningChatsAndNormalAgentsKeepsAllStates() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-running-review", "--fixture-agent-family"])
        let home = Sim.element(app, "home.agents")
        let menu = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || menu.isHittable }
        if !home.isHittable {
            menu.tap()
            Sim.wait(app, "drawer.dashboard").tap()
        }
        let count = Sim.wait(app, "home.working")
        XCTAssertTrue(count.label.contains("at work"), count.label)
        let agents = count.label.replacingOccurrences(of: " at work", with: "")
        count.tap()
        let summary = Sim.wait(app, "agents.summary")
        XCTAssertTrue(summary.label.contains(" · " + agents + " in "), summary.label)
        let running = Sim.element(app, "agent.fixture/ws-tie.tab-review")
        let waiting = Sim.element(app, "agent.fixture/ws-tie.tab-rule")
        for _ in 0..<4 where !running.exists { app.swipeUp() }
        XCTAssertTrue(running.exists)
        XCTAssertFalse(waiting.exists)
        XCTAssertFalse(Sim.element(app, "inspect.title").exists)
        XCTAssertFalse(Sim.element(app, "composer.text").exists)
        Sim.shot("home-working-agents")
        app.navigationBars.buttons["Done"].firstMatch.tap()
        Sim.wait(app, "home.agents").tap()
        Sim.wait(app, "agents.summary")
        for _ in 0..<4 where !waiting.exists { app.swipeUp() }
        XCTAssertTrue(waiting.exists)
        XCTAssertTrue(running.exists)
        XCTAssertFalse(Sim.element(app, "inspect.title").exists)
    }
}
