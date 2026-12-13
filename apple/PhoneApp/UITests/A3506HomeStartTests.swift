import XCTest

@MainActor
final class A3506HomeStartTests: XCTestCase {
    func test_a3506_reviewBackAndDismissKeepTheDraftUntilExplicitCreate() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture"])
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || chat.isHittable }
        if !home.isHittable {
            chat.tap()
            Sim.wait(app, "drawer.dashboard").tap()
        }
        let start = Sim.wait(app, "home.start")
        Sim.until(15, "A paired project is ready") { start.isEnabled && start.isHittable }
        start.tap()
        let review = Sim.wait(app, "home.start.review")
        XCTAssertFalse(review.isEnabled)
        XCTAssertFalse(Sim.element(app, "newWorkspace.create").exists)
        Sim.wait(app, "newWorkspace.target").tap()
        let target = app.buttons["bastion · Home Mac"]
        XCTAssertTrue(target.waitForExistence(timeout: 10))
        target.tap()
        let message = "Review the setup from Home"
        let prompt = Sim.wait(app, "newWorkspace.prompt")
        prompt.tap()
        app.typeText(message)
        Sim.until(10, "Review is reachable above the keyboard") { review.isEnabled && review.isHittable }
        review.tap()
        Sim.wait(app, "newWorkspace.model")
        Sim.wait(app, "home.start.back").tap()
        XCTAssertEqual(prompt.value as? String, message)
        Sim.wait(app, "newWorkspace.close").tap()
        Sim.until(10, "Return to Dashboard with the draft") { start.isHittable && start.label.contains("draft") }
        XCTAssertFalse(Sim.element(app, "screen.chat").exists)
        start.tap()
        Sim.wait(app, "home.start.review")
        XCTAssertEqual(prompt.value as? String, message)
        review.tap()
        let create = Sim.wait(app, "newWorkspace.create")
        Sim.until(15, "Reviewed project and model ready") { create.isEnabled && create.isHittable }
        Sim.shot("home-start-review")
        create.tap()
        Sim.until(25, "One message in the newly created chat") {
            Sim.element(app, "screen.chat").exists &&
                app.staticTexts.matching(NSPredicate(format: "label == %@", message)).count == 1
        }
        Sim.wait(app, "chat.menu").tap()
        Sim.wait(app, "drawer.dashboard").tap()
        Sim.until(10, "Sent text is cleared") { start.isHittable && start.label.contains("What should we build?") }
    }
}
