import XCTest

@MainActor
final class A4158BranchUsageTests: XCTestCase {
    func test_a4158_unpricedChildNeverBorrowsTheLeadAmount() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-agent-turns"])
        let agents = Sim.element(app, "home.agents")
        let menu = Sim.element(app, "chat.menu")
        Sim.until(30, "Home or last chat") { agents.exists || menu.exists }
        if !agents.exists {
            menu.tap()
            Sim.wait(app, "drawer.dashboard").tap()
        }
        Sim.wait(app, "home.agents").tap()
        Sim.wait(app, "agents.switch")
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("review activity")
        let lead = app.buttons.matching(NSPredicate(format: "label == %@", "Agent details, Recorded run")).firstMatch
        Sim.until(20, "Recorded run in Agents") { lead.isHittable }
        lead.tap()
        Sim.wait(app, "inspect.title")

        func reveal(_ node: XCUIElement) {
            for _ in 0..<4 where !node.exists || !node.isHittable { app.swipeUp() }
            XCTAssertTrue(node.isHittable)
        }
        let check = Sim.element(app, "inspect.usage")
        let own = Sim.element(app, "inspect.usage.agent")
        reveal(check)
        XCTAssertFalse(own.exists)
        check.tap()
        Sim.until(15, "own report or visible failure") {
            own.exists || Sim.element(app, "inspect.usage.error").exists
        }
        XCTAssertFalse(Sim.element(app, "inspect.usage.error").exists)
        XCTAssertTrue(own.label.contains("1 reported turn today") && own.label.contains("$1.25"), own.label)
        let branch = Sim.element(app, "inspect.usage.branch")
        reveal(branch)
        XCTAssertTrue(branch.label.contains("2 reported turns today") && branch.label.contains("Cost not reported"), branch.label)
        let child = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "inspect.usage.member.")).firstMatch
        reveal(child)
        XCTAssertTrue(child.label.contains("Recorded helper") && child.label.contains("Cost not reported"), child.label)
        XCTAssertFalse(own.label.contains("Cost not reported"))
        XCTAssertFalse(Sim.element(app, "agent.turns.detail").exists)
    }
}
