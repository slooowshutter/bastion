import XCTest

@MainActor
final class A3831TurnPreviewTests: XCTestCase {
    func test_a3831_reviewPromptAndResponseThenReturnToTheSameTurn() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-agent-turns"])
        let home = Sim.element(app, "home.agents")
        let menu = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.exists || menu.exists }
        if !home.exists {
            menu.tap()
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
            for _ in 0..<4 where !node.exists || !node.isHittable {
                if node.exists && node.frame.midY < app.frame.midY { app.swipeDown() } else { app.swipeUp() }
            }
            XCTAssertTrue(node.exists && node.isHittable)
        }
        let recorded = Sim.element(app, "inspect.turns")
        reveal(recorded)
        recorded.tap()
        let turn = Sim.wait(app, "agent.turns.detail")
        let toggle = Sim.element(app, "agent.turns.preview")
        let prompt = Sim.element(app, "agent.turns.preview.prompt")
        let answer = Sim.element(app, "agent.turns.preview.response")
        reveal(toggle)
        XCTAssertFalse(prompt.exists || answer.exists)
        toggle.tap()
        Sim.wait(app, "agent.turns.preview.prompt")
        reveal(answer)
        XCTAssertTrue(prompt.label.contains("Check the activity chart labels."), prompt.label)
        XCTAssertTrue(answer.label.contains("The chart labels match the recorded dates."), answer.label)
        XCTAssertFalse(Sim.element(app, "agent.turns.preview.failure").exists)
        XCTAssertFalse(Sim.element(app, "agent.turns.calls.detail").exists)
        Sim.shot("recorded-turn-preview")
        reveal(toggle)
        toggle.tap()
        Sim.until(10, "Closed preview on the same recorded turn") {
            !prompt.exists && !answer.exists && turn.exists && turn.label.contains("$1.25")
        }
        XCTAssertFalse(Sim.element(app, "composer.text").exists)
    }
}
