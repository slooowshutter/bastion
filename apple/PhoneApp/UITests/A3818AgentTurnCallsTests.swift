import XCTest

@MainActor
final class A3818AgentTurnCallsTests: XCTestCase {
    func test_a3818_reviewBothCallsThenReturnToTheSameTurn() {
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
        Sim.wait(app, "inspect.title")

        func reveal(_ node: XCUIElement) {
            for _ in 0..<4 where !node.exists || !node.isHittable { app.swipeUp() }
            XCTAssertTrue(node.exists && node.isHittable)
        }
        let panel = Sim.element(app, "inspect.turns")
        reveal(panel)
        panel.tap()
        let turn = Sim.wait(app, "agent.turns.detail")
        let toggle = Sim.element(app, "agent.turns.calls")
        let detail = Sim.element(app, "agent.turns.calls.detail")
        reveal(toggle)
        XCTAssertEqual(toggle.label, "Show tool calls")
        XCTAssertFalse(detail.exists)
        toggle.tap()
        Sim.wait(app, "agent.turns.calls.detail")
        reveal(detail)
        XCTAssertTrue(detail.label.contains("Read") && detail.label.contains("Allowed once")
            && detail.label.contains("375 ms"), detail.label)
        Sim.shot("recorded-turn-call")
        Sim.wait(app, "agent.turns.calls.older").tap()
        Sim.until(10, "Second call has an independent outcome and duration") {
            detail.label.contains("Edit") && detail.label.contains("Denied") && detail.label.contains("Duration unavailable")
        }
        Sim.wait(app, "agent.turns.calls.newer").tap()
        Sim.until(10, "Back to first call") { detail.label.contains("Read") && detail.label.contains("375 ms") }
        XCTAssertEqual(toggle.label, "Hide tool calls")
        toggle.tap()
        Sim.until(10, "Turn is still visible") { !detail.exists && turn.exists && turn.label.contains("$1.25") }
        XCTAssertFalse(Sim.element(app, "composer.text").exists)
    }
}
