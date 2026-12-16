import XCTest

@MainActor
final class A4480ChatThoughtsSimTests: XCTestCase {
    func test_a4480_hideThoughtsKeepsToolsAndApprovalAndResetsInFixture() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "-phone.opensOnHome", "YES"])
        func preference() -> XCUIElement {
            Sim.wait(app, "home.menu").tap()
            Sim.wait(app, "drawer.settings").tap()
            let toggle = Sim.wait(app, "settings.thinking")
            for _ in 0..<4 where !toggle.isHittable { app.swipeUp() }
            Sim.until(10, "The thought preference is reachable") { toggle.isHittable }
            return toggle
        }
        let toggle = preference()
        XCTAssertEqual(toggle.label, "What the agent thought")
        XCTAssertEqual(toggle.value as? String, "1")
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        Sim.until(10, "Hide thought lines") { toggle.value as? String == "0" }
        Sim.wait(app, "settings.done").tap()
        Sim.wait(app, "home.menu").tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        let approval = Sim.wait(app, "approval.dock")
        let pill = Sim.wait(app, "chat.steps")
        for _ in 0..<4 where !pill.isHittable { app.swipeDown() }
        Sim.until(10, "The tool is reachable") { pill.isHittable }
        pill.tap()
        XCTAssertTrue(Sim.wait(app, "chat.step.tool-1").label.contains("Duration 3s"))
        XCTAssertTrue(approval.exists)
        app.terminate()
        app.launch()
        XCTAssertEqual(preference().value as? String, "1")
    }
}
