import XCTest

@MainActor
final class A3559PhoneOrganizationTests: XCTestCase {
    private func projects() -> XCUIApplication {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--setup-failed"])
        let projects = Sim.element(app, "home.projects")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { projects.exists || chat.exists }
        if !projects.exists {
            chat.tap()
            Sim.wait(app, "drawer.dashboard").tap()
        }
        Sim.wait(app, "home.projects").tap()
        let all = Sim.wait(app, "projects.all")
        XCTAssertTrue(all.isSelected)
        let personal = Sim.wait(app, "projects.organization.0")
        XCTAssertTrue(personal.label.contains("Personal") && personal.label.contains("Home Mac"), personal.label)
        personal.tap()
        let summary = Sim.wait(app, "projects.organization.summary")
        Sim.until(15, "Two actual repositories and the assigned account") {
            summary.label.contains("2 repositories") && summary.label.contains("Claude account b")
                && summary.label.contains("workspaces") && personal.isSelected
        }
        return app
    }

    func test_a3559_scopeFindsARepositoryAndOpensItsAgents() {
        let app = projects()
        Sim.shot("organization-projects")
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        search.tap()
        search.typeText("bastion-sample")
        let agents = Sim.wait(app, "project.agents.fixture/proj-fixture")
        Sim.until(10, "Repository search") { agents.isHittable && !Sim.element(app, "project.agents.fixture/proj-fitfight").exists }
        agents.tap()
        Sim.wait(app, "agents.project")
        Sim.wait(app, "agent.fixture/ws-tie.tab-rule")
    }

    func test_a3559_allAndOrganizationRetainDirectWorkspaceNavigation() {
        let app = projects()
        Sim.wait(app, "projects.all").tap()
        Sim.until(10, "Back to All") { !Sim.element(app, "projects.organization.summary").exists }
        Sim.wait(app, "projects.organization.0").tap()
        Sim.wait(app, "projects.organization.summary")
        let row = Sim.wait(app, "project.workspace.fixture/ws-tie")
        row.tap()
        Sim.wait(app, "screen.chat")
        Sim.until(10, "The original workspace opens") { Sim.element(app, "chat.title").label.contains("Standings tie-break") }
    }
}
