import XCTest

@MainActor
final class A3657MemoryTests: XCTestCase {
    private func memory(supported: Bool) -> XCUIApplication {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture"] + (supported ? ["--fixture-owner-memory"] : []))
        Sim.until(30, "Dashboard or last chat") {
            Sim.element(app, "home.memory").exists || Sim.element(app, "chat.menu").exists
        }
        if !Sim.element(app, "home.memory").exists {
            Sim.wait(app, "chat.menu").tap()
            Sim.wait(app, "drawer.dashboard").tap()
        }
        Sim.wait(app, "home.memory").tap()
        return app
    }

    func test_a3657_rememberMoveReviewAndForgetOnTheSelectedMac() {
        let app = memory(supported: true)
        Sim.wait(app, "memory.empty")
        XCTAssertTrue(Sim.wait(app, "memory.machine").label.contains("Home Mac"))
        Sim.wait(app, "memory.remember").tap()
        XCTAssertFalse(Sim.wait(app, "memory.save").isEnabled)
        let words = Sim.wait(app, "memory.words")
        words.tap()
        words.typeText("Fixture note")
        Sim.wait(app, "memory.save").tap()
        Sim.wait(app, "memory.learned")
        Sim.wait(app, "memory.source")
        XCTAssertEqual(Sim.wait(app, "memory.words").value as? String, "Fixture note")
        Sim.wait(app, "memory.kind").tap()
        app.buttons["Facts"].firstMatch.tap()
        Sim.wait(app, "memory.save").tap()
        Sim.until(10, "Moved after confirmation from Mac") {
            Sim.element(app, "memory.message").exists && Sim.element(app, "memory.message").label == "Moved to Facts"
        }
        Sim.wait(app, "memory.forget").tap()
        Sim.wait(app, "memory.confirm").tap()
        Sim.wait(app, "memory.empty")
        Sim.wait(app, "memory.done").tap()
        Sim.wait(app, "home.memory").tap()
        Sim.wait(app, "memory.empty")
        XCTAssertFalse(Sim.element(app, "memory.undo").exists)
    }

    func test_a3657_unavailableMacDisablesRememberAndExplainsGuessed() {
        let app = memory(supported: false)
        Sim.wait(app, "memory.retry")
        XCTAssertFalse(Sim.wait(app, "memory.remember").isEnabled)
        app.segmentedControls.firstMatch.buttons["Guessed"].tap()
        Sim.wait(app, "memory.unsupported")
        XCTAssertFalse(Sim.element(app, "memory.words").exists)
    }
}
