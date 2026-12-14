import XCTest

@MainActor
final class A3811NeedsYouAgentTests: XCTestCase {
    func test_a3811_openTheAskingAgentThenReturnToTheSameApprovalAndDraft() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-before-request"])
        let home = Sim.element(app, "home.menu")
        let menu = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || menu.isHittable }
        (home.isHittable ? home : menu).tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        Sim.wait(app, "approval.allow")
        let composer = Sim.wait(app, "composer.text")
        let draft = "Still reviewing the request"
        composer.tap()
        app.typeText(draft)
        menu.tap()
        Sim.wait(app, "drawer.needsYou").tap()
        Sim.wait(app, "needsYou.command")
        let inspect = Sim.wait(app, "needsYou.before.agent")
        XCTAssertTrue(inspect.label.contains("See its whole run"))
        inspect.tap()
        XCTAssertEqual(Sim.wait(app, "inspect.title").label, "Tie-break rule")
        XCTAssertEqual(Sim.wait(app, "inspect.pending").label, "1 pending approval · 0 queued messages")
        XCTAssertFalse(Sim.element(app, "needsYou.allow").exists)
        XCTAssertFalse(Sim.element(app, "approval.allow").exists)
        Sim.shot("needs-you-agent")
        Sim.wait(app, "inspect.done").tap()
        Sim.wait(app, "screen.needsYou")
        Sim.until(15, "Same request still needs consent") {
            !Sim.element(app, "inspect.title").exists && Sim.element(app, "needsYou.allow").isHittable
        }
        let chat = Sim.wait(app, "needsYou.before.open")
        XCTAssertTrue(chat.label.contains("Open chat"))
        chat.tap()
        Sim.until(15, "Same pending chat with the original unsent text") {
            composer.value as? String == draft && Sim.element(app, "approval.allow").isHittable
        }
    }
}
