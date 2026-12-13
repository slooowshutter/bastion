import XCTest

@MainActor
final class A3565NeedsYouStepsTests: XCTestCase {
    private let draft = "Still considering this request"

    private func ready(currentStep: Bool) -> XCUIApplication {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--setup-failed"] + (currentStep ? ["--fixture-before-request"] : []))
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.exists || chat.exists }
        (home.exists ? home : chat).tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        Sim.wait(app, "approval.allow")
        let field = Sim.wait(app, "composer.text")
        Sim.until(15, "Live chat") { field.isHittable && field.isEnabled }
        field.tap()
        app.typeText(draft)
        chat.tap()
        Sim.wait(app, "drawer.needsYou").tap()
        Sim.wait(app, "screen.needsYou")
        Sim.wait(app, "needsYou.command")
        return app
    }

    func test_a3565_openingTheVerifiedRunPreservesTheDraftAndPendingRequest() {
        let app = ready(currentStep: true)
        XCTAssertEqual(Sim.wait(app, "needsYou.before").label, "Before it asked")
        let step = Sim.wait(app, "needsYou.before.step.0")
        XCTAssertTrue(step.label.contains("Read") && step.label.contains("done") && step.label.contains("2 lines of output"), step.label)
        XCTAssertFalse(step.label.contains("fixture line"))
        XCTAssertFalse(Sim.element(app, "needsYou.before.step.1").exists)
        Sim.shot("needs-you-before")
        Sim.wait(app, "needsYou.before.open").tap()
        Sim.until(15, "Same chat with unsent draft and an unanswered approval") {
            Sim.element(app, "composer.text").value as? String == self.draft && Sim.element(app, "approval.allow").isHittable
        }
    }

    func test_a3565_theEarlierTurnsToolNeverAppearsAsContextForThisApproval() {
        let app = ready(currentStep: false)
        XCTAssertTrue(Sim.wait(app, "needsYou.allow").isEnabled)
        XCTAssertFalse(Sim.element(app, "needsYou.before").exists)
        XCTAssertFalse(Sim.element(app, "needsYou.before.open").exists)
    }
}
