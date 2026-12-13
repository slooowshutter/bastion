import XCTest

@MainActor
final class A3549PhoneRailNeedsTests: XCTestCase {
    private func ready(draft: String? = nil) -> XCUIApplication {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--setup-failed"])
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.exists || chat.exists }
        (home.exists ? home : chat).tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        let field = Sim.wait(app, "composer.text")
        Sim.until(15, "Live chat") { field.isEnabled && field.isHittable }
        if let draft {
            field.tap()
            app.typeText(draft)
        }
        chat.tap()
        Sim.wait(app, "drawer.rail").tap()
        Sim.wait(app, "rail.project.fixture.proj-fixture").tap()
        Sim.wait(app, "rail.title")
        let needs = Sim.wait(app, "rail.needs")
        XCTAssertTrue(needs.label.contains("1"), needs.label)
        needs.tap()
        Sim.wait(app, "rail.needs.panel")
        XCTAssertTrue(needs.isSelected)
        let card = Sim.wait(app, "rail.waiting.fixture/ws-tie.tab-rule")
        XCTAssertTrue(card.label.contains("Standings tie-break") && card.label.contains("Home Mac"), card.label)
        let command = Sim.wait(app, "needsYou.command")
        XCTAssertTrue(command.label.contains("npm run dev -- --port 3000"), command.label)
        return app
    }

    func test_a3549_switchingAndBackingOutKeepTheDraftAndLeaveTheRequestUnanswered() {
        let draft = "Keep this local draft"
        let app = ready(draft: draft)
        Sim.shot("rail-needs")
        Sim.wait(app, "rail.project.fixture.proj-fitfight").tap()
        XCTAssertTrue(Sim.wait(app, "rail.title").label.contains("fitfight"))
        XCTAssertFalse(Sim.element(app, "needsYou.allow").exists)
        Sim.wait(app, "rail.needs").tap()
        Sim.wait(app, "needsYou.deny")
        Sim.wait(app, "rail.back").tap()
        Sim.until(10, "Back leaves the rail only") {
            !Sim.element(app, "rail.needs.panel").exists && Sim.element(app, "rail.home").isHittable
        }
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.35)).tap()
        Sim.until(10, "The original draft and approval are untouched") {
            let field = Sim.element(app, "composer.text")
            return field.isHittable && field.value as? String == draft && Sim.element(app, "approval.allow").isHittable
        }
    }

    private func answer(_ button: String, result: String) {
        let app = ready()
        let action = Sim.wait(app, "needsYou." + button)
        XCTAssertTrue(action.isHittable)
        action.tap()
        let response = Sim.wait(app, "needsYou.response")
        Sim.until(15, "The result stays in the panel when the card clears") {
            response.label.contains(result) && !Sim.element(app, "needsYou.command").exists
                && !Sim.element(app, "rail.waiting.fixture/ws-tie.tab-rule").exists
        }
        XCTAssertTrue(Sim.wait(app, "rail.needs.open").label.contains("0 waiting"))
        Sim.wait(app, "rail.needs.open").tap()
        Sim.wait(app, "screen.needsYou")
        Sim.wait(app, "needsYou.test.fixture.ws-admin.charts")
        XCTAssertFalse(Sim.element(app, "needsYou.ask.fixture.tab-rule").exists)
    }

    func test_a3549_denyOnlyTheVerifiedFixtureRequest() {
        answer("deny", result: "Denied in Standings tie-break")
    }

    func test_a3549_allowTheVerifiedFixtureRequestOnce() {
        answer("allow", result: "Allowed once in Standings tie-break")
    }
}
