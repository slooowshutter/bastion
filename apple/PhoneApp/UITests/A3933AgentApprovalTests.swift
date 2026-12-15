import XCTest

@MainActor final class A3933AgentApprovalTests: XCTestCase {
    private func answer(_ decision: String) {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-agent-turns", "--fixture-review-approval"])
        let home = Sim.element(app, "home.menu")
        let menu = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || menu.isHittable }
        (home.isHittable ? home : menu).tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        let composer = Sim.wait(app, "composer.text")
        let draft = "Keep the original request for later"
        composer.tap()
        app.typeText(draft)
        menu.tap()
        Sim.wait(app, "drawer.dashboard").tap()
        Sim.wait(app, "home.agents").tap()
        Sim.wait(app, "agents.switch")
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        search.tap()
        search.typeText("review activity\n")
        let agent = app.buttons.matching(NSPredicate(format: "label == %@", "Agent details, Recorded run")).firstMatch
        Sim.until(20, "Recorded run in Agents") { agent.exists && agent.isHittable && app.keyboards.count == 0 }
        agent.tap()
        XCTAssertEqual(Sim.wait(app, "inspect.title").label, "Recorded run")
        let pending = Sim.wait(app, "inspect.pending")
        XCTAssertTrue(pending.label.hasPrefix("1 pending approval"))
        let review = Sim.wait(app, "inspect.approval")
        review.tap()
        let close = Sim.wait(app, "inspect.approval.close")
        XCTAssertTrue(Sim.wait(app, "needsYou.command").label.contains("npm run dev -- --port 3000"))
        Sim.shot("agent-approval-" + decision)
        close.tap()
        Sim.until(10, "Closed without answering") {
            review.isHittable && pending.label.hasPrefix("1 pending approval") && !close.exists
        }
        review.tap()
        Sim.wait(app, "inspect.approval.close")
        Sim.wait(app, "needsYou." + decision).tap()
        Sim.until(15, "Only the reviewed agent is resolved") {
            pending.exists && pending.label.hasPrefix("0 pending approvals") && !review.exists && !close.exists
        }
        Sim.wait(app, "inspect.done").tap()
        Sim.wait(app, "home.menu").tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        Sim.until(15, "The original draft and approval are untouched") {
            composer.value as? String == draft && Sim.element(app, "approval.allow").isHittable
        }
    }

    func test_a3933_allowOnce() { answer("allow") }
    func test_a3933_deny() { answer("deny") }
}
