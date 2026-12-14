import XCTest

@MainActor final class A3634UsagePriorityTests: XCTestCase {
    func test_a3634_usageKeepsTheAccountUntilConfirmedAndDoesNotChangeTheOpenChat() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-account-priority"])
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.exists || chat.exists }
        (home.exists ? home : chat).tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        let approval = Sim.wait(app, "approval.allow")
        chat.tap()
        Sim.wait(app, "drawer.settings").tap()
        let usage = Sim.wait(app, "settings.usage")
        for _ in 0..<4 where !usage.isHittable { app.swipeUp() }
        usage.tap()
        let first = Sim.wait(app, "usage.accounts.first")
        let choose = Sim.wait(app, "usage.accounts.pick")
        XCTAssertTrue(first.label.contains("Claude account b") && choose.label.contains("Claude account c"))
        for _ in 0..<4 where !choose.isHittable { app.swipeUp() }
        Sim.shot("usage-priority")
        choose.tap()
        let cancel = app.alerts.buttons["Cancel"].firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 10))
        cancel.tap()
        Sim.until(10, "Cancel keeps the current account") { choose.isHittable && first.label.contains("Claude account b") }
        choose.tap()
        let confirm = app.alerts.buttons["Use first"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 10))
        confirm.tap()
        Sim.until(15, "Usage reflects the updated organization") {
            first.label.contains("Claude account c") && choose.label.contains("Claude account b")
        }
        Sim.wait(app, "usage.done").tap()
        Sim.wait(app, "settings.done").tap()
        Sim.until(15, "Original chat still has its unanswered request") { approval.isHittable }
    }
}
