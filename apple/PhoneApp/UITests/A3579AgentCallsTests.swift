import XCTest

@MainActor
final class A3579AgentCallsTests: XCTestCase {
    func test_a3579_agentsToLoadedToolCallsAndBackPreservesAnUnansweredRequestAndDraft() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--setup-failed", "--fixture-before-request"])
        Sim.until(30, "Dashboard or last chat") {
            Sim.element(app, "home.agents").exists || Sim.element(app, "chat.menu").exists
        }
        if !Sim.element(app, "home.agents").exists {
            Sim.wait(app, "chat.menu").tap()
            Sim.wait(app, "drawer.dashboard").tap()
        }
        Sim.wait(app, "home.agents", 10).tap()
        Sim.wait(app, "agent.fixture/ws-tie.tab-rule", 10).tap()
        Sim.wait(app, "approval.allow")
        let draft = "Hold the request for review"
        let composer = Sim.wait(app, "composer.text")
        Sim.until(15, "Live composer") { composer.isHittable && composer.isEnabled }
        composer.tap()
        app.typeText(draft)
        Sim.wait(app, "chat.title").tap()
        Sim.wait(app, "chats.calls").tap()

        let first = Sim.wait(app, "calls.row.0")
        XCTAssertTrue(first.label.contains("Read") && first.label.contains("done"), first.label)
        XCTAssertTrue(Sim.wait(app, "calls.row.1").label.contains("Terminal"))
        XCTAssertFalse(Sim.element(app, "calls.row.2").exists)
        Sim.wait(app, "calls.filter.Read").tap()
        Sim.until(10, "Only Read calls") { !Sim.element(app, "calls.row.1").exists }
        Sim.wait(app, "calls.row.0").tap()
        XCTAssertEqual(Sim.wait(app, "calls.input").label, "No input recorded.")
        let output = Sim.wait(app, "calls.output").label
        XCTAssertTrue(output.contains("First fixture line") && output.contains("Second fixture line"))
        Sim.shot("agents-tool-calls")
        Sim.wait(app, "calls.filter.All").tap()
        Sim.wait(app, "calls.row.1")
        XCTAssertFalse(Sim.element(app, "calls.output").exists)
        Sim.wait(app, "calls.done").tap()
        let same = Sim.wait(app, "chat.tab.tab-rule")
        XCTAssertTrue(same.isSelected)
        same.tap()
        Sim.until(15, "The same draft and unanswered approval remain") {
            composer.value as? String == draft && Sim.element(app, "approval.allow").isHittable
        }
    }
}
