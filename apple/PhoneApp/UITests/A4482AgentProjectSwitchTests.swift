import XCTest

@MainActor final class A4482AgentProjectSwitchTests: XCTestCase {
    func test_a4482_emptyRepositorySurvivesBothSwitchesUntilAllProjectsIsChosen() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-running-servers"])
        let agents = Sim.element(app, "home.agents")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { agents.exists || chat.isHittable }
        if !agents.exists {
            chat.tap()
            Sim.wait(app, "drawer.dashboard").tap()
        }
        Sim.wait(app, "home.agents").tap()
        Sim.wait(app, "agents.project").tap()
        let charts = app.buttons["Charts · Home Mac"]
        XCTAssertTrue(charts.waitForExistence(timeout: 10))
        charts.tap()
        let summary = Sim.wait(app, "agents.summary")
        Sim.until(10, "The empty repository has a name and a count") {
            summary.label.contains("Charts · Home Mac") && summary.label.contains("0 agents")
                && app.staticTexts["No agents in Charts"].exists
        }
        Sim.wait(app, "agents.state.needsYou").tap()
        Sim.until(10, "Filtered empty state") { app.staticTexts["No matching agents"].exists }
        Sim.wait(app, "agents.switch").tap()
        Sim.wait(app, "projects.clearRepository")
        Sim.wait(app, "project.workspace.fixture/7e877044-fe03-46b4-a71f-13504c593835")
        XCTAssertFalse(Sim.element(app, "project.workspace.fixture/ws-tie").exists)
        Sim.wait(app, "agents.switch").tap()
        Sim.until(10, "Back to Charts with all states") {
            summary.exists && summary.label.contains("Charts · Home Mac")
                && Sim.element(app, "agents.state.all").isSelected && app.staticTexts["No agents in Charts"].exists
        }
        Sim.wait(app, "projects.all").tap()
        Sim.until(10, "The All choice clears an individual repository") { summary.label.contains("All projects") }
        Sim.wait(app, "agent.fixture/ws-tie.tab-rule")
    }
}
