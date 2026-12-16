import XCTest

@MainActor final class A4345AgentProjectToolsTests: XCTestCase {
    func test_a4345_closeReadOnlyToolsBackToTheSameAgentWithApprovalIntact() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-agent-turns", "--fixture-review-approval", "--fixture-hub-retry"])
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
        search.typeText("review activity\n")
        let open = app.buttons.matching(NSPredicate(format: "label == %@", "Agent details, Recorded run")).firstMatch
        Sim.until(20, "Selected agent visible") { open.isHittable && app.keyboards.count == 0 }
        open.tap()
        let project = Sim.wait(app, "inspect.project.open")
        let pending = Sim.wait(app, "inspect.pending")
        XCTAssertTrue(pending.label.hasPrefix("1 pending approval"))
        Sim.wait(app, "inspect.project.actions").tap()
        Sim.wait(app, "inspect.project.tools").tap()
        let scope = Sim.wait(app, "project.tools.scope")
        XCTAssertTrue(scope.label.contains("bastion") && scope.label.contains("Home Mac"))
        XCTAssertTrue(app.staticTexts["docs"].waitForExistence(timeout: 10))
        XCTAssertFalse(Sim.element(app, "tools.machine").exists)
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'tools.retry.'")).firstMatch.exists)
        Sim.wait(app, "tools.done").tap()
        Sim.until(10, "Same agent and project") { !scope.exists && project.isHittable }
        XCTAssertEqual(Sim.wait(app, "inspect.title").label, "Recorded run")
        XCTAssertTrue(pending.label.hasPrefix("1 pending approval"))
        Sim.wait(app, "inspect.approval")
    }
}
