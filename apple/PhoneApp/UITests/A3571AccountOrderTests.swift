import XCTest

@MainActor
final class A3571AccountOrderTests: XCTestCase {
    func test_a3571_cancelThenConfirmOnlyTheNewChatOrderAndKeepTheCurrentChat() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-account-priority"])
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.exists || chat.exists }
        (home.exists ? home : chat).tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        Sim.wait(app, "approval.allow")
        chat.tap()
        Sim.wait(app, "drawer.settings").tap()
        Sim.wait(app, "sheet.settings")
        let week = Sim.wait(app, "settings.accounts.weekly_all")
        week.tap()
        let first = Sim.wait(app, "settings.accounts.first")
        let pick = Sim.wait(app, "settings.accounts.pick")
        XCTAssertTrue(first.label.contains("Claude account b") && pick.label.contains("Claude account c"))
        if !pick.isHittable { app.swipeUp() }
        pick.tap()
        let cancel = app.alerts.buttons["Cancel"].firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 10))
        for text in ["Home Mac", "Personal", "Claude account c", "limit", "restarts"] {
            XCTAssertTrue(app.alerts.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch.exists)
        }
        cancel.tap()
        Sim.until(10, "Cancel leaves the original account first") { pick.isHittable && first.label.contains("Claude account b") }
        pick.tap()
        let confirm = app.alerts.buttons["Use first"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 10))
        confirm.tap()
        Sim.until(15, "Only the host order changed") {
            first.label.contains("Claude account c") && pick.label.contains("Claude account b") && week.isSelected
        }
        let active = NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", "Claude account b", "In use")
        XCTAssertTrue(app.descendants(matching: .any).matching(active).firstMatch.exists)
        Sim.shot("settings-first-claude")
        Sim.wait(app, "settings.done").tap()
        Sim.until(15, "Original chat still has its unanswered request") { Sim.element(app, "approval.allow").isHittable }
    }
}
