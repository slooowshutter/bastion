import XCTest

@MainActor
final class A3640AgentScopeTests: XCTestCase {
    private func home() -> XCUIApplication {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-agent-scope"])
        let agents = Sim.element(app, "home.agents")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { agents.exists || chat.exists }
        if !agents.exists {
            chat.tap()
            Sim.wait(app, "drawer.dashboard").tap()
        }
        Sim.wait(app, "home.agents")
        return app
    }

    func test_a3640_agentsAndProjectsFollowTheSameMacAndOwnerIncludingEmptyAndAll() {
        let app = home()
        Sim.wait(app, "home.agents").tap()
        let studio = Sim.wait(app, "projects.organization.1")
        XCTAssertTrue(studio.label.contains("Studio") && studio.label.contains("Home Mac"))
        studio.tap()
        let summary = Sim.wait(app, "agents.summary")
        Sim.until(10, "Named empty organization") {
            studio.isSelected && summary.label.contains("Studio") && summary.label.contains("0 agents")
                && app.staticTexts["No agents in Studio"].exists
        }
        XCTAssertFalse(Sim.element(app, "agent.fixture/ws-tie.tab-rule").exists)
        Sim.shot("agents-empty-organization")
        Sim.wait(app, "agents.switch").tap()
        Sim.wait(app, "project.agents.fixture/proj-fitfight")
        XCTAssertTrue(studio.isSelected)
        XCTAssertFalse(Sim.element(app, "project.agents.fixture/proj-fixture").exists)
        Sim.wait(app, "projects.organization.0").tap()
        Sim.wait(app, "project.agents.fixture/proj-fixture")
        Sim.wait(app, "agents.switch").tap()
        Sim.until(10, "Personal agents") { summary.exists && summary.label.contains("Personal") }
        Sim.wait(app, "agent.fixture/ws-tie.tab-rule")
        Sim.shot("agents-organization")
        Sim.wait(app, "projects.all").tap()
        Sim.until(10, "All agents") { summary.label.contains("All projects") }
    }

    func test_a3640_changeOfOwnerClearsPreviouslyInspectedAgentWithoutOpeningItsChat() {
        let app = home()
        Sim.wait(app, "home.projects").tap()
        Sim.wait(app, "inspect.project.fixture/ws-tie").tap()
        Sim.wait(app, "inspect.choice.fixture/ws-tie.tab-rule").tap()
        XCTAssertEqual(Sim.wait(app, "inspect.title").label, "Tie-break rule")
        Sim.wait(app, "inspect.done").tap()
        Sim.wait(app, "home.projects").tap()
        Sim.wait(app, "projects.organization.1").tap()
        Sim.wait(app, "project.agents.fixture/proj-fitfight")
        app.navigationBars.buttons["Done"].firstMatch.tap()
        Sim.wait(app, "home.agents").tap()
        Sim.wait(app, "agents.summary")
        XCTAssertFalse(Sim.element(app, "inspect.title").exists)
        XCTAssertFalse(Sim.element(app, "approval.allow").exists)
    }
}
