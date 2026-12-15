import XCTest

@MainActor
final class A3651AgentDetailTests: XCTestCase {
    private func agents(family: Bool) -> XCUIApplication {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-running-review"] + (family ? ["--fixture-agent-family"] : []))
        Sim.until(30, "Dashboard or last chat") {
            Sim.element(app, "home.agents").exists || Sim.element(app, "chat.menu").exists
        }
        if !Sim.element(app, "home.agents").exists {
            Sim.wait(app, "chat.menu").tap()
            Sim.wait(app, "drawer.dashboard").tap()
        }
        Sim.wait(app, "home.agents").tap()
        Sim.wait(app, "agents.switch")
        return app
    }

    private func field(_ app: XCUIApplication, _ name: String) -> String {
        let item = Sim.wait(app, "inspect." + name)
        return item.label + " " + (item.value as? String ?? "")
    }

    func test_a3651_inspectTheRunningSearchResultAndCancelStop() {
        let app = agents(family: false)
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        search.tap()
        search.typeText("review before merge")
        Sim.wait(app, "inspect.agent.fixture/ws-tie.tab-review").tap()
        XCTAssertEqual(Sim.wait(app, "inspect.title").label, "Review before merge")
        XCTAssertTrue(field(app, "state").contains("Running"))
        XCTAssertTrue(field(app, "model").lowercased().contains("opus"))
        XCTAssertEqual(Sim.wait(app, "inspect.pending").label, "0 pending approvals · 0 queued messages")
        let stop = "agent.stop.fixture/ws-tie.tab-review"
        Sim.wait(app, stop).tap()
        Sim.wait(app, "agent.stop.confirm")
        let cancel = app.alerts.buttons["Cancel"].firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 10))
        cancel.tap()
        Sim.until(10, "Stop is still available") {
            !app.alerts.firstMatch.exists && Sim.element(app, stop).isHittable
        }
        XCTAssertFalse(Sim.element(app, "composer.text").exists)
    }

    func test_a3651_inspectPendingRequestAndChildWithoutOpeningChatOrOfferingStop() {
        let app = agents(family: true)
        Sim.wait(app, "inspect.agent.fixture/ws-tie.tab-rule").tap()
        XCTAssertEqual(Sim.wait(app, "inspect.title").label, "Tie-break rule")
        XCTAssertTrue(field(app, "state").contains("Needs you"))
        XCTAssertEqual(Sim.wait(app, "inspect.pending").label, "1 pending approval · 0 queued messages")
        XCTAssertFalse(Sim.element(app, "agent.stop.fixture/ws-tie.tab-rule").exists)
        XCTAssertFalse(Sim.element(app, "approval.allow").exists)
        Sim.wait(app, "inspect.team.tab-review").tap()
        let title = Sim.element(app, "inspect.title")
        Sim.until(10, "Child details") { title.exists && title.label == "Review before merge" }
        XCTAssertFalse(Sim.element(app, "agent.stop.fixture/ws-tie.tab-review").exists)
        XCTAssertFalse(Sim.element(app, "composer.text").exists)
    }
}
