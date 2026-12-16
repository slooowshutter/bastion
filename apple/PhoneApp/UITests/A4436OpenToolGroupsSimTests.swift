import XCTest

@MainActor
final class A4436OpenToolGroupsSimTests: XCTestCase {
    func test_a4436_openRowsWithoutOpeningDetailsAndResetFixturePreferences() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "-phone.opensOnHome", "YES"])
        func preference() -> XCUIElement {
            Sim.wait(app, "home.menu").tap()
            Sim.wait(app, "drawer.settings").tap()
            let toggle = Sim.wait(app, "settings.toolsOpen")
            for _ in 0..<4 where !toggle.isHittable { app.swipeUp() }
            Sim.until(10, "The switch is reachable") { toggle.isHittable }
            return toggle
        }
        let toggle = preference()
        XCTAssertEqual(toggle.label, "Open tool groups")
        XCTAssertEqual(toggle.value as? String, "0")
        let control = toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5))
        control.tap()
        Sim.until(10, "Opt in") { toggle.value as? String == "1" }
        control.tap()
        Sim.until(10, "Opt out") { toggle.value as? String == "0" }
        control.tap()
        Sim.until(10, "Open new groups") { toggle.value as? String == "1" }
        Sim.wait(app, "settings.done").tap()
        Sim.wait(app, "home.menu").tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        Sim.wait(app, "approval.dock")
        let row = Sim.wait(app, "chat.step.tool-1")
        XCTAssertFalse(Sim.element(app, "chat.step.tool-1.input").exists)
        XCTAssertFalse(Sim.element(app, "chat.step.tool-1.output").exists)
        Sim.wait(app, "chat.steps").tap()
        Sim.until(15, "The group closes and the pending approval remains") {
            !row.exists && Sim.element(app, "approval.allow").isHittable
        }
        app.terminate()
        app.launch()
        XCTAssertEqual(preference().value as? String, "0")
    }
}
