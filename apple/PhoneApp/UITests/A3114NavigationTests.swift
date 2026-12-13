import XCTest

@MainActor
final class A3114NavigationTests: XCTestCase {
    private func dashboard() -> XCUIApplication {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--setup-failed"])
        Sim.until(30, "Dashboard or last chat") {
            Sim.element(app, "home.agents").exists || Sim.element(app, "chat.menu").exists
        }
        if !Sim.element(app, "home.agents").exists {
            Sim.wait(app, "chat.menu").tap()
            Sim.wait(app, "drawer.dashboard").tap()
        }
        Sim.wait(app, "home.agents", 10)
        return app
    }

    func test_a3114_agentsFindAndOpenASecondChat() {
        let app = dashboard()
        Sim.wait(app, "home.agents").tap()
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("review before merge")
        let result = Sim.wait(app, "agent.fixture/ws-tie.tab-review", 10)
        Sim.shot("agents-search")
        result.tap()
        Sim.wait(app, "screen.chat", 10)
        Sim.shot("agents-chat")
    }

    func test_a3114_projectsOpenScopedAgents() {
        let app = dashboard()
        Sim.wait(app, "home.projects").tap()
        let agents = Sim.wait(app, "project.agents.fixture/proj-fixture", 15)
        Sim.shot("projects")
        agents.tap()
        Sim.wait(app, "agents.project", 10)
        Sim.wait(app, "agent.fixture/ws-tie.tab-rule", 10)
        Sim.shot("project-agents")
    }

    func test_a3114_focusOnAnUnfinishedSetup() {
        let app = dashboard()
        Sim.wait(app, "home.needsYou", 15).tap()
        Sim.wait(app, "needsYou.filter.do", 10).tap()
        Sim.wait(app, "needsYou.setup.fixture.ws-checkout", 10)
        XCTAssertFalse(Sim.element(app, "needsYou.ask.fixture.tab-rule").exists)
        Sim.shot("needs-do")
        Sim.wait(app, "needsYou.filter.all").tap()
        Sim.wait(app, "needsYou.ask.fixture.tab-rule", 10)
    }
}
