import XCTest

@MainActor final class A3763StepStripTests: XCTestCase {
    func test_a3763_tapMeasuredTimeAndFilterToAnUntimedTool() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--setup-failed", "--fixture-before-request"])
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.exists || chat.exists }
        (home.exists ? home : chat).tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        let approval = Sim.wait(app, "approval.allow")
        Sim.wait(app, "chat.title").tap()
        Sim.wait(app, "chats.calls").tap()
        let strip = Sim.wait(app, "agent.steps.timeline")
        strip.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.3)).tap()
        Sim.until(10, "Measured terminal step") {
            (strip.value as? String)?.contains("3s") == true && Sim.element(app, "calls.input").exists
        }
        XCTAssertTrue(Sim.wait(app, "calls.input").label.contains("npm test"))
        Sim.shot("agent-step-timing")
        Sim.wait(app, "calls.filter.Read").tap()
        Sim.until(10, "No inferred duration for the untimed read") {
            !strip.exists && !Sim.element(app, "calls.input").exists
        }
        Sim.wait(app, "calls.done").tap()
        Sim.wait(app, "chat.tab.tab-rule").tap()
        Sim.until(10, "Approval still unanswered") { approval.isHittable }
    }
}
