import XCTest

@MainActor final class A4664AgentUsageTests: XCTestCase {
    func test_a4664_checkMatchingLeadUsageThenReturnToTheFilteredList() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-agent-turns"])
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
        let check = Sim.wait(app, "agents.usage")
        let close = Sim.element(app, "agents.usage.close")
        let family = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", "agents.usage.family.")).firstMatch
        Sim.until(10, "Only the matching lead") {
            app.keyboards.count == 0 && check.isHittable
                && app.buttons.matching(NSPredicate(format: "label == %@", "Agent details, Recorded run")).firstMatch.exists
        }
        XCTAssertFalse(family.exists || close.exists)
        check.tap()
        Sim.until(15, "Verified family report") { close.isHittable && family.exists }
        XCTAssertTrue(family.label.contains("Recorded run") && family.label.contains("2 reported turns"), family.label)
        XCTAssertTrue(family.label.contains("Cost not reported"), family.label)
        let own = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "agents.usage.own.", "Recorded run")).firstMatch
        XCTAssertTrue(own.exists && own.label.contains("$1.25"), own.label)
        close.tap()
        Sim.until(15, "Same Agents list") { check.isHittable && !close.exists && !family.exists }
        XCTAssertEqual(search.value as? String, "Recorded run")
        XCTAssertTrue(Sim.element(app, "agents.inbox").exists)
    }
}
