import XCTest

@MainActor
final class A3861ApprovalHistoryTests: XCTestCase {
    func test_a3861_backgroundHistoryDoesNotAnswerOrLeaveTheOtherChat() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-agent-turns", "--fixture-review-approval"])
        let home = Sim.element(app, "home.menu")
        let menu = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || menu.isHittable }
        (home.isHittable ? home : menu).tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        let composer = Sim.wait(app, "composer.text")
        let draft = "Still checking a different request"
        composer.tap()
        app.typeText(draft)
        menu.tap()
        Sim.wait(app, "drawer.needsYou").tap()
        Sim.wait(app, "needsYou.command")
        let scope = Sim.element(app, "inspect.recent.scope")
        let check = Sim.element(app, "inspect.recent")
        for _ in 0..<4 where !check.isHittable { app.swipeUp() }
        XCTAssertFalse(scope.exists)
        Sim.wait(app, "inspect.recent").tap()
        Sim.wait(app, "inspect.recent.scope")
        let strip = Sim.wait(app, "agent.steps.timeline")
        strip.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)).tap()
        XCTAssertTrue(Sim.wait(app, "calls.output").label.contains("Activity labels verified."))
        Sim.shot("needs-you-recorded-history")
        Sim.wait(app, "calls.done").tap()
        Sim.until(15, "The same recorded call is available") { !scope.exists && check.isHittable }
        Sim.wait(app, "needsYou.menu").tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        let approval = Sim.element(app, "approval.allow")
        Sim.until(15, "The drawer finished closing over the chat") {
            !Sim.element(app, "drawer.workspace.fixture.ws-tie").exists && menu.isHittable
                && composer.isHittable && approval.exists && !approval.frame.isEmpty && app.frame.intersects(approval.frame)
        }
        Sim.until(15, "The original draft and approval are untouched") {
            composer.value as? String == draft && approval.isHittable
        }
    }
}
