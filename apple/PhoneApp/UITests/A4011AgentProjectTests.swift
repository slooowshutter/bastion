import XCTest

@MainActor final class A4011AgentProjectTests: XCTestCase {
    func test_a4011_fromAgentSearchToItsExactProjectAndBackWithoutOpeningAnotherChat() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-agent-turns"])
        let home = Sim.element(app, "home.menu")
        let menu = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || menu.isHittable }
        (home.isHittable ? home : menu).tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        let composer = Sim.wait(app, "composer.text")
        let draft = "Return to my project draft"
        composer.tap()
        app.typeText(draft)
        menu.tap()
        Sim.wait(app, "drawer.dashboard").tap()
        Sim.wait(app, "home.agents").tap()
        Sim.wait(app, "agents.switch")
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        search.tap()
        search.typeText("review activity")
        let agent = app.buttons.matching(NSPredicate(format: "label == %@", "Agent details, Recorded run")).firstMatch
        Sim.until(20, "Selected agent visible") { agent.isHittable }
        agent.tap()
        XCTAssertEqual(Sim.wait(app, "inspect.title").label, "Recorded run")
        let project = Sim.wait(app, "inspect.project.open")
        XCTAssertTrue((project.label + " " + (project.value as? String ?? "")).contains("bastion"))
        project.tap()
        Sim.wait(app, "projects.clearRepository")
        Sim.wait(app, "project.workspace.fixture/ws-tie")
        XCTAssertFalse(Sim.element(app, "project.agents.fixture/proj-fitfight").exists)
        XCTAssertFalse(Sim.element(app, "inspect.title").exists)
        XCTAssertFalse(composer.exists)
        Sim.shot("agent-project")
        Sim.wait(app, "agents.switch").tap()
        Sim.wait(app, "agents.summary")
        XCTAssertFalse(Sim.element(app, "inspect.title").exists)
        app.navigationBars.buttons["Done"].firstMatch.tap()
        Sim.wait(app, "home.menu").tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        Sim.until(15, "Original draft remains unsent") { composer.value as? String == draft }
    }
}
