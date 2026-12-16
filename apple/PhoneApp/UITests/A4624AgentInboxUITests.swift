import XCTest

@MainActor final class A4624AgentInboxTests: XCTestCase {
    func test_a4624_reviewThenDeclineAFilteredWaitingCommandWithoutLeavingAgents() throws {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-agent-turns", "--fixture-review-approval"])
        let agents = Sim.element(app, "home.agents")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { agents.isHittable || chat.isHittable }
        if !agents.isHittable {
            chat.tap()
            Sim.wait(app, "drawer.dashboard").tap()
        }
        Sim.wait(app, "home.agents").tap()
        Sim.wait(app, "agents.switch")
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        search.tap()
        search.typeText("Recorded run\n")
        let inbox = Sim.wait(app, "agents.inbox")
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@",
                                                   "agents.inbox.row.", "Recorded run")).firstMatch
        let review = Sim.element(app, "inspect.approval")
        Sim.until(10, "Search completed") { inbox.isHittable && app.keyboards.count == 0 }
        XCTAssertFalse(row.exists)
        inbox.tap()
        Sim.until(10, "Waiting agent") { row.isHittable }
        XCTAssertFalse(review.exists)
        row.tap()
        Sim.wait(app, "inspect.approval").tap()
        XCTAssertTrue(Sim.wait(app, "needsYou.command").label.contains("npm run dev -- --port 3000"))
        Sim.wait(app, "inspect.approval.close").tap()
        Sim.until(15, "Closed without answering") { review.isHittable && row.exists }
        review.tap()
        Sim.wait(app, "needsYou.deny").tap()
        let empty = Sim.element(app, "agents.inbox.empty")
        Sim.until(20, "Only this question left the inbox") { empty.exists && !row.exists && !review.exists && inbox.isHittable }
        XCTAssertEqual(search.value as? String, "Recorded run")
        // Active iOS search replaces the normal navigation controls until cancelled.
        let buttons = app.buttons.matching(NSPredicate(format: "label IN[c] %@", ["close", "Cancel"]))
        let closeSearch = try XCTUnwrap(buttons.allElementsBoundByIndex.last(where: { $0.isHittable }))
        closeSearch.tap()
        Sim.until(10, "Agents toolbar restored") { Sim.element(app, "agents.switch").isHittable }
        XCTAssertEqual(Sim.element(app, "agents.switch").label, "Projects")
    }
}
