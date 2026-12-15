import XCTest

@MainActor
final class A3620AgentDetailsTests: XCTestCase {
    private func home() -> XCUIApplication {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-agent-family"])
        Sim.until(30, "Dashboard or last chat") {
            Sim.element(app, "home.agents").exists || Sim.element(app, "chat.menu").exists
        }
        if !Sim.element(app, "home.agents").exists {
            Sim.wait(app, "chat.menu").tap()
            Sim.wait(app, "drawer.dashboard").tap()
        }
        Sim.wait(app, "home.agents")
        return app
    }

    func test_a3620_workingAndMacActionsKeepTheSpecificAgentWhenReturning() {
        let app = home()
        let work = Sim.element(app, "inspect.working.fixture/ws-ide")
        for _ in 0..<4 where !work.isHittable { app.swipeUp() }
        Sim.wait(app, "inspect.working.fixture/ws-ide").tap()
        XCTAssertEqual(Sim.wait(app, "inspect.title").label, "IDE rebuild")
        Sim.wait(app, "inspect.done").tap()
        Sim.wait(app, "home.agents").tap()
        XCTAssertEqual(Sim.wait(app, "inspect.title").label, "IDE rebuild")
        Sim.wait(app, "inspect.done").tap()
        let mac = Sim.element(app, "inspect.machine.fixture")
        for _ in 0..<3 where !mac.isHittable { app.swipeUp() }
        Sim.wait(app, "inspect.machine.fixture").tap()
        Sim.wait(app, "inspect.choice.fixture/ws-tie.tab-review").tap()
        XCTAssertEqual(Sim.wait(app, "inspect.title").label, "Review before merge")
        XCTAssertFalse(Sim.element(app, "composer.text").exists)
    }

    func test_a3620_projectsTeamAndOnlyExplicitlyOpeningTheChatShowsTheRequest() {
        let app = home()
        Sim.wait(app, "home.projects").tap()
        Sim.wait(app, "inspect.project.fixture/ws-tie").tap()
        Sim.wait(app, "inspect.choice.fixture/ws-tie.tab-rule").tap()
        let title = Sim.wait(app, "inspect.title")
        XCTAssertEqual(title.label, "Tie-break rule")
        Sim.shot("agents-detail")
        Sim.wait(app, "inspect.team.tab-review").tap()
        Sim.until(10, "Child details") { title.exists && title.label == "Review before merge" }
        Sim.wait(app, "inspect.team.tab-rule").tap()
        Sim.until(10, "Parent details") { title.exists && title.label == "Tie-break rule" }
        XCTAssertFalse(Sim.element(app, "approval.allow").exists)
        Sim.wait(app, "inspect.chat").tap()
        Sim.wait(app, "approval.allow")
        XCTAssertTrue(Sim.wait(app, "chat.title").label.contains("Tie-break rule"))
    }
}
