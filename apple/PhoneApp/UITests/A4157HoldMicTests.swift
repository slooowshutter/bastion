import XCTest

@MainActor
final class A4157HoldMicTests: XCTestCase {
    private func openIdleChat() -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--fixture"]
        app.resetAuthorizationStatus(for: .microphone)
        app.launch()
        Sim.until(30, "Home or last chat") {
            Sim.element(app, "home.menu").exists || Sim.element(app, "chat.menu").exists
        }
        Sim.wait(app, Sim.element(app, "home.menu").exists ? "home.menu" : "chat.menu").tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        let title = Sim.wait(app, "chat.title")
        title.tap()
        let idle = Sim.wait(app, "chat.tab.tab-badge")
        XCTAssertTrue(idle.label.contains("Idle"))
        idle.tap()
        Sim.until(15, "the selected chat is idle") { title.isHittable && title.label.contains("Tie badge copy") }
        let mic = Sim.wait(app, "composer.dictate", 20)
        Sim.until(20, "the microphone is available") { mic.isEnabled && mic.isHittable }
        return app
    }

    private func decline() {
        XCTAssertTrue(Sim.tapAlert(["Don’t Allow", "Don't Allow"], 20), "Expected a microphone request")
    }

    func test_a4157_holdOnAnEmptyDraftRequestsPermissionAndNeverSends() {
        let app = openIdleChat()
        Sim.wait(app, "composer.dictate").press(forDuration: 1.2)
        decline()
        let mic = Sim.wait(app, "composer.dictate")
        Sim.until(15, "back to the idle composer") { mic.isEnabled && mic.isHittable }
        XCTAssertFalse(Sim.element(app, "composer.dictateDone").exists)
        XCTAssertFalse(Sim.element(app, "composer.stop").exists)
        XCTAssertFalse(Sim.wait(app, "composer.send").isEnabled)
    }

    func test_a4157_ineligibleHoldNeverBecomesATapAndRefusalPreservesTypedWords() {
        let app = openIdleChat()
        let field = Sim.wait(app, "composer.text")
        field.tap()
        field.typeText("Check the draft")
        let mic = Sim.wait(app, "composer.dictate")
        mic.press(forDuration: 1.2)
        XCTAssertFalse(Sim.element(app, "composer.dictateDone").exists)
        XCTAssertTrue(mic.isHittable)
        mic.tap()
        Sim.wait(app, "composer.dictateCancel", 10)
        Sim.wait(app, "composer.dictateDone", 5)
        decline()
        let line = Sim.wait(app, "composer.dictateError", 20)
        XCTAssertEqual(line.label, "Bastion needs the microphone. Turn it on in Settings, Privacy, Microphone.")
        XCTAssertTrue(Sim.wait(app, "composer.dictate").isEnabled)
        XCTAssertFalse(Sim.element(app, "composer.dictateDone").exists)
        XCTAssertTrue((field.value as? String)?.contains("Check the draft") == true)
        field.tap()
        field.typeText(" again")
        Sim.until(10, "editing clears the error") { !line.exists }
    }
}
