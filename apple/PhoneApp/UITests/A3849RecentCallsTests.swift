import XCTest

@MainActor
final class A3849RecentCallsTests: XCTestCase {
    func test_a3849_inspectARecordedStepAndReturnWithoutOpeningChat() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-agent-turns"])
        let home = Sim.element(app, "home.agents")
        let menu = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.exists || menu.exists }
        if !home.exists {
            menu.tap()
            Sim.wait(app, "drawer.dashboard").tap()
        }
        Sim.wait(app, "home.agents").tap()
        Sim.wait(app, "agents.switch")
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        search.tap()
        search.typeText("review activity")
        let inspect = app.buttons.matching(NSPredicate(format: "label == %@", "Agent details, Recorded run")).firstMatch
        Sim.until(20, "Recorded run in Agents") { inspect.exists }
        inspect.tap()
        Sim.wait(app, "inspect.title")

        let open = Sim.element(app, "inspect.recent")
        let scope = Sim.element(app, "inspect.recent.scope")
        let input = Sim.element(app, "calls.input")
        for _ in 0..<4 where !open.exists || !open.isHittable { app.swipeUp() }
        XCTAssertFalse(scope.exists || input.exists)
        open.tap()
        Sim.wait(app, "inspect.recent.scope")
        XCTAssertTrue(scope.label.contains("Earlier events"), scope.label)
        XCTAssertFalse(input.exists || Sim.element(app, "approval.allow").exists)
        let strip = Sim.wait(app, "agent.steps.timeline")
        strip.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)).tap()
        Sim.until(10, "Measured read with recorded input") {
            (strip.value as? String)?.contains("375 ms") == true && input.exists
        }
        XCTAssertTrue(input.label.contains("Activity"), input.label)
        XCTAssertTrue(Sim.wait(app, "calls.output").label.contains("Activity labels verified."))
        Sim.shot("recent-tool-history")
        Sim.wait(app, "calls.done").tap()
        Sim.until(10, "Back on the same agent") { !scope.exists && open.isHittable }
        XCTAssertFalse(input.exists || Sim.element(app, "composer.text").exists)
    }
}
