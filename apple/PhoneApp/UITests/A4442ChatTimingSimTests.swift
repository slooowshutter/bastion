import XCTest

@MainActor
final class A4442ChatTimingSimTests: XCTestCase {
    func test_a4442_timingPreferenceKeepsReplyAndPendingApprovalAndResetsInFixture() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "-phone.opensOnHome", "YES"])
        func preference(from menu: String) -> XCUIElement {
            Sim.wait(app, menu).tap()
            Sim.wait(app, "drawer.settings").tap()
            let toggle = Sim.wait(app, "settings.times")
            for _ in 0..<4 where !toggle.isHittable { app.swipeUp() }
            Sim.until(10, "The timing setting is reachable") { toggle.isHittable }
            return toggle
        }
        Sim.wait(app, "home.menu").tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        let approval = Sim.wait(app, "approval.dock")
        let copy = Sim.element(app, "reply.copy.turn-t1")
        let caption = Sim.element(app, "reply.meta.turn-t1")
        for _ in 0..<4 where !copy.isHittable { app.swipeDown() }
        Sim.until(10, "Timed reply with Copy") {
            copy.isHittable && caption.exists && caption.label.contains("worked for 48s")
        }
        Sim.shot("chat-turn-caption")
        let toggle = preference(from: "chat.menu")
        XCTAssertEqual(toggle.label, "Times and durations")
        XCTAssertEqual(toggle.value as? String, "1")
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        Sim.until(10, "Hide message timing") { toggle.value as? String == "0" }
        Sim.wait(app, "settings.done").tap()
        Sim.wait(app, "chat.menu")
        for _ in 0..<4 where !copy.isHittable { app.swipeDown() }
        Sim.until(10, "Model and actions remain in the open chat") {
            caption.exists && caption.label == "Opus 5.5" && copy.isHittable && approval.exists
        }
        app.terminate()
        app.launch()
        XCTAssertEqual(preference(from: "home.menu").value as? String, "1")
    }
}
