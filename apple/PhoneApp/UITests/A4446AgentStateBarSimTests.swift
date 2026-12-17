import XCTest

@MainActor final class A4446AgentStateBarSimTests: XCTestCase {
    func test_a4446_selectAnEmptyStateThenSearchAndClearItWithinTheSameOrganization() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-agent-scope"])
        let agents = Sim.element(app, "home.agents")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { agents.exists || chat.isHittable }
        if !agents.exists {
            chat.tap()
            Sim.wait(app, "drawer.dashboard").tap()
        }
        Sim.wait(app, "home.agents").tap()
        let studio = Sim.wait(app, "projects.organization.1")
        studio.tap()
        let needs = Sim.wait(app, "agents.state.needsYou")
        let all = Sim.wait(app, "agents.state.all")
        Sim.until(10, "Empty Studio counts") { studio.isSelected && all.isSelected && needs.label == "Needs you · 0" }
        needs.tap()
        Sim.until(10, "Zero is selectable") { needs.isSelected && app.staticTexts["No matching agents"].exists }

        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        search.tap()
        search.typeText("x")
        let filters = Sim.wait(app, "agents.filters")
        let scope = filters.value as? String ?? ""
        XCTAssertTrue(scope.contains("Studio") && scope.contains("Needs you"))
        XCTAssertFalse(needs.exists)
        search.typeText(XCUIKeyboardKey.delete.rawValue)
        Sim.until(10, "Restore the selected state") { !filters.exists && needs.isSelected && all.isHittable }
        all.tap()
        Sim.until(10, "Clear just the state") {
            all.isSelected && studio.isSelected && app.staticTexts["No agents in Studio"].exists
        }
    }
}
