import XCTest

@MainActor
final class A3672ProjectLayoutsTests: XCTestCase {
    private func projects() -> XCUIApplication {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-agent-scope"])
        let projects = Sim.element(app, "home.projects")
        let menu = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { projects.exists || menu.exists }
        if !projects.exists {
            menu.tap()
            Sim.wait(app, "drawer.dashboard").tap()
        }
        Sim.wait(app, "home.projects").tap()
        XCTAssertEqual(Sim.wait(app, "projects.layout").value as? String, "List")
        return app
    }

    private func choose(_ title: String, in app: XCUIApplication) {
        let menu = Sim.wait(app, "projects.layout")
        menu.tap()
        Sim.wait(app, "projects.layout." + title.lowercased()).tap()
        Sim.until(10, title) { menu.value as? String == title }
    }

    func test_a3672_emptyProjectPreservesScopeAcrossBoardTableAndAgents() {
        let app = projects()
        let studio = Sim.wait(app, "projects.organization.1")
        studio.tap()
        for title in ["Board", "Table"] {
            choose(title, in: app)
            XCTAssertTrue(studio.isSelected)
            Sim.wait(app, "project.agents.fixture/proj-fitfight")
            XCTAssertFalse(Sim.element(app, "project.agents.fixture/proj-fixture").exists)
        }
        Sim.wait(app, "agents.switch").tap()
        Sim.wait(app, "agents.summary")
        XCTAssertFalse(Sim.element(app, "projects.layout").exists)
        Sim.wait(app, "agents.switch").tap()
        XCTAssertEqual(Sim.wait(app, "projects.layout").value as? String, "Table")
        Sim.wait(app, "projects.organization.0").tap()
        Sim.wait(app, "project.workspace.fixture/ws-tie").tap()
        Sim.wait(app, "approval.dock")
    }

    func test_a3672_monthNavigationAndGalleryKeepAgentInspectionSeparateFromOpeningChat() {
        let app = projects()
        choose("Calendar", in: app)
        let month = Sim.wait(app, "projects.calendar.month")
        let today = month.label
        Sim.wait(app, "projects.calendar.previous").tap()
        Sim.until(10, "Previous month") { month.label != today }
        Sim.wait(app, "projects.calendar.today").tap()
        Sim.until(10, "Current month") { month.label == today }
        choose("Timeline", in: app)
        Sim.wait(app, "project.workspace.fixture/ws-tie")
        Sim.shot("projects-timeline")
        choose("Gallery", in: app)
        Sim.wait(app, "inspect.project.fixture/ws-tie").tap()
        Sim.wait(app, "inspect.choice.fixture/ws-tie.tab-rule").tap()
        XCTAssertEqual(Sim.wait(app, "inspect.title").label, "Tie-break rule")
        XCTAssertFalse(Sim.element(app, "composer.text").exists)
        Sim.wait(app, "inspect.chat").tap()
        Sim.wait(app, "approval.dock")
    }
}
