import XCTest

@MainActor
final class A3603StepTimingTests: XCTestCase {
    func test_a3603_measuredStepStillExpandsAndKeepsTheApprovalAndDraft() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture"])
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.exists || chat.exists }
        (home.exists ? home : chat).tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        let approval = Sim.wait(app, "approval.allow")
        let composer = Sim.wait(app, "composer.text")
        Sim.until(15, "Live composer") { composer.isHittable && composer.isEnabled }
        let draft = "Check that duration"
        composer.tap()
        app.typeText(draft)
        Sim.wait(app, "chat.title").tap()
        Sim.wait(app, "chat.tab.tab-rule").tap()
        let pill = Sim.wait(app, "chat.steps")
        XCTAssertTrue(pill.label.hasPrefix("Ran the scoring tests"), pill.label)
        pill.tap()
        let step = Sim.wait(app, "chat.step.tool-1")
        XCTAssertTrue(step.label.contains("Duration 3s"), step.label)
        step.tap()
        XCTAssertTrue(Sim.wait(app, "chat.step.tool-1.input").label.contains("npm test -- lib/scoring"))
        Sim.wait(app, "chat.step.tool-1.output")
        Sim.shot("timed-step")
        step.tap()
        pill.tap()
        Sim.until(15, "The same draft and unanswered approval remain") {
            composer.value as? String == draft && approval.isHittable && !step.exists
        }
    }
}
