import XCTest

@MainActor
final class A3769AgentTurnsTests: XCTestCase {
    func test_a3769_explicitHistoryFollowsOnlyTheChosenAgent() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-agent-turns"])
        let home = Sim.element(app, "home.agents")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.exists || chat.exists }
        if !home.exists {
            chat.tap()
            Sim.wait(app, "drawer.dashboard").tap()
        }
        Sim.wait(app, "home.agents").tap()
        Sim.wait(app, "agents.switch")
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        search.tap()
        search.typeText("review activity")
        let agent = app.buttons.matching(NSPredicate(format: "label == %@", "Agent details, Recorded run")).firstMatch
        Sim.until(20, "Recorded run in Agents") { agent.exists }
        agent.tap()
        let panel = Sim.element(app, "inspect.turns")
        let detail = Sim.element(app, "agent.turns.detail")
        func reveal(_ node: XCUIElement) {
            for _ in 0..<4 where !node.exists || !node.isHittable { app.swipeUp() }
            XCTAssertTrue(node.exists && node.isHittable)
        }
        Sim.wait(app, "inspect.title")
        reveal(panel)
        XCTAssertFalse(detail.exists)
        panel.tap()
        Sim.wait(app, "agent.turns.detail")
        reveal(detail)
        XCTAssertTrue(detail.label.contains("Completed") && detail.label.contains("$1.25") && detail.label.contains("12500 ms"), detail.label)
        Sim.shot("recorded-agent-turns")
        let child = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label BEGINSWITH %@",
                                                    "inspect.family.", "Recorded helper,")).firstMatch
        XCTAssertTrue(child.isHittable)
        child.tap()
        Sim.until(10, "Child selected, prior report closed") { child.isSelected && !detail.exists }
        let title = Sim.element(app, "inspect.title")
        if !title.exists { app.swipeDown() }
        XCTAssertEqual(Sim.wait(app, "inspect.title").label, "Recorded helper")
        reveal(panel)
        XCTAssertFalse(detail.exists)
        panel.tap()
        Sim.wait(app, "agent.turns.detail")
        reveal(detail)
        XCTAssertTrue(detail.label.contains("Interrupted") && detail.label.contains("Cost unavailable") && detail.label.contains("0 ms"), detail.label)
        XCTAssertFalse(Sim.element(app, "composer.text").exists)
    }
}
