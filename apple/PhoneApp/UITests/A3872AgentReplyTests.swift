import XCTest

@MainActor
final class A3872AgentReplyTests: XCTestCase {
    func test_a3872_aPreviewFollowsOnlyTheChosenAgentAndDismissesToDetails() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-agent-turns", "--fixture-chat-previews"])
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
        let child = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label BEGINSWITH %@",
                                                    "inspect.family.", "Recorded helper,")).firstMatch
        XCTAssertTrue(child.isHittable)
        child.tap()
        Sim.until(10, "Child selected") { child.isSelected }
        let check = Sim.element(app, "inspect.reply")
        let reply = Sim.element(app, "inspect.reply.line")
        for _ in 0..<4 where !check.exists || !check.isHittable { app.swipeUp() }
        XCTAssertFalse(reply.exists)
        check.tap()
        XCTAssertEqual(Sim.wait(app, "inspect.reply.line").label, "The activity chart is ready to review.")
        XCTAssertFalse(Sim.element(app, "inspect.recent.scope").exists)
        Sim.shot("agent-recorded-reply")
        Sim.wait(app, "inspect.reply.done").tap()
        Sim.until(15, "Return to the same agent") { !reply.exists && check.isHittable && child.isSelected }
        XCTAssertFalse(Sim.element(app, "composer.text").exists || Sim.element(app, "approval.allow").exists)
        Sim.wait(app, "inspect.recent").tap()
        Sim.wait(app, "inspect.recent.scope")
        XCTAssertFalse(reply.exists)
        Sim.wait(app, "calls.done").tap()
        Sim.until(15, "Back to details after tool calls") { check.isHittable && child.isSelected }
    }
}
