import XCTest

@MainActor final class A4673AgentActivityTests: XCTestCase {
    func test_a4673_matchingAgentsShareTheActivityListAndItsChatDestination() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-agent-turns"])
        let agents = Sim.element(app, "home.agents")
        let menu = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { agents.isHittable || menu.isHittable }
        if !agents.isHittable {
            menu.tap()
            Sim.wait(app, "drawer.dashboard").tap()
        }
        Sim.wait(app, "home.agents").tap()
        Sim.wait(app, "agents.switch")
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        search.tap()
        search.typeText("Recorded run\n")
        let disclosure = Sim.wait(app, "agents.activity")
        let timeline = Sim.element(app, "agents.activity.report.chats")
        Sim.until(12, "Search settled") { disclosure.isHittable && app.keyboards.count == 0 }
        XCTAssertFalse(timeline.exists)
        disclosure.tap()
        Sim.until(10, "One matching chat") { timeline.isHittable && timeline.label.contains("1 chat in the last 24 hours") }
        timeline.tap()
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "activity.chat."))
        Sim.until(10, "Only the matching agent appears") {
            rows.count == 1 && rows.firstMatch.isHittable && rows.firstMatch.label.contains("Recorded run")
        }
        Sim.wait(app, "activity.done").tap()
        Sim.until(10, "The filter and count survive closing the list") {
            timeline.isHittable && !Sim.element(app, "activity.done").exists
        }
        XCTAssertEqual(search.value as? String, "Recorded run")
        timeline.tap()
        Sim.until(10, "A new hourly list") { rows.count == 1 && rows.firstMatch.isHittable }
        rows.firstMatch.tap()
        Sim.until(20, "The selected chat opens") { menu.isHittable && !disclosure.exists }
    }
}
