import XCTest

@MainActor
final class A3501HomeAnswerTests: XCTestCase {
    private func answer(_ button: String, result: String) {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture"])
        let home = Sim.element(app, "home.menu")
        let menu = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || menu.isHittable }
        if !home.isHittable {
            menu.tap()
            Sim.wait(app, "drawer.dashboard").tap()
        }
        let card = Sim.wait(app, "home.waiting.fixture/ws-tie.tab-rule")
        XCTAssertTrue(card.label.contains("Standings tie-break") && card.label.contains("Home Mac"))
        let command = Sim.wait(app, "needsYou.command")
        XCTAssertTrue(command.label.contains("npm run dev -- --port 3000"))
        let action = Sim.wait(app, "needsYou." + button)
        if !action.isHittable { app.swipeUp() }
        XCTAssertTrue(action.isHittable)
        Sim.shot("home-answer-" + button)
        action.tap()
        let response = Sim.wait(app, "needsYou.response")
        Sim.until(15, "Result survives removal of the answered card") {
            home.isHittable && response.label.contains(result) && !card.exists && !command.exists
        }
        XCTAssertFalse(Sim.element(app, "screen.chat").exists)
        response.tap()
        let all = Sim.wait(app, "home.needsYou")
        if !all.isHittable { app.swipeDown() }
        all.tap()
        Sim.wait(app, "screen.needsYou")
        Sim.wait(app, "needsYou.test.fixture.ws-admin.charts")
        XCTAssertFalse(Sim.element(app, "needsYou.ask.fixture.tab-rule").exists)
    }

    func test_a3501_denyFromDashboard() {
        answer("deny", result: "Denied in Standings tie-break")
    }

    func test_a3501_allowOnceFromDashboard() {
        answer("allow", result: "Allowed once in Standings tie-break")
    }
}
