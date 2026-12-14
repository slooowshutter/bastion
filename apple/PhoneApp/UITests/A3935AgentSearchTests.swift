import XCTest

@MainActor final class A3935AgentSearchTests: XCTestCase {
    func test_a3935_firstAgentIsReachableAboveTheOpenKeyboard() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-agent-turns", "--fixture-review-approval"])
        let home = Sim.element(app, "home.menu")
        let menu = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || menu.isHittable }
        (home.isHittable ? home : menu).tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        let composer = Sim.wait(app, "composer.text")
        let draft = "Return to my original question"
        composer.tap()
        app.typeText(draft)
        menu.tap()
        Sim.wait(app, "drawer.dashboard").tap()
        Sim.wait(app, "home.agents").tap()
        Sim.wait(app, "projects.organization.0").tap()
        let summary = Sim.wait(app, "agents.summary")
        Sim.until(10, "Personal organization selected") { summary.label.contains("Personal") }
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        search.tap()
        let query = "review activity"
        search.typeText(query)
        let filters = Sim.wait(app, "agents.filters")
        XCTAssertTrue((filters.value as? String ?? "").contains("Personal"))
        search.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: query.count))
        Sim.until(10, "Scope returns unchanged") { summary.exists && summary.label.contains("Personal") && !filters.exists }
        search.typeText(query)
        let keyboard = app.keyboards.firstMatch
        let agent = app.buttons.matching(NSPredicate(format: "label == %@", "Agent details, Recorded run")).firstMatch
        Sim.until(15, "Result above keyboard and unobscured by search") {
            agent.isHittable && keyboard.exists && agent.frame.maxY < keyboard.frame.minY && !agent.frame.intersects(search.frame)
        }
        Sim.shot("agents-keyboard-search")
        agent.tap()
        XCTAssertEqual(Sim.wait(app, "inspect.title").label, "Recorded run")
        Sim.wait(app, "inspect.approval")
        Sim.wait(app, "inspect.done").tap()
        Sim.wait(app, "home.menu").tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        Sim.until(15, "The original draft and approval still belong to the first chat") {
            composer.value as? String == draft && Sim.element(app, "approval.allow").isHittable
        }
    }
}
