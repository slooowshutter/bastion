import XCTest

@MainActor final class A4188AgentModelTests: XCTestCase {
    func test_a4188_modelSearchKeepsDetailsReachableWithTheKeyboardOpen() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-agent-family"])
        let home = Sim.element(app, "home.menu")
        let menu = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || menu.isHittable }
        (home.isHittable ? home : menu).tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        Sim.wait(app, "approval.allow")
        menu.tap()
        Sim.wait(app, "drawer.dashboard").tap()
        Sim.wait(app, "home.agents").tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        search.tap()
        search.typeText("Opus")
        let row = Sim.wait(app, "agent.fixture/ws-tie.tab-rule")
        let inspect = Sim.wait(app, "inspect.agent.fixture/ws-tie.tab-rule")
        let keyboard = app.keyboards.firstMatch
        Sim.until(15, "The configured model and its details are visible above the keyboard") {
            row.label.contains("Opus 5.5") && keyboard.exists && inspect.isHittable
                && inspect.frame.maxY < keyboard.frame.minY && !inspect.frame.intersects(search.frame)
        }
        inspect.tap()
        XCTAssertEqual(Sim.wait(app, "inspect.title").label, "Tie-break rule")
        let model = Sim.wait(app, "inspect.model")
        XCTAssertTrue((model.label + (model.value as? String ?? "")).contains("Opus 5.5"))
        XCTAssertTrue(Sim.wait(app, "inspect.pending").label.contains("1 pending approval"))
    }
}
