import XCTest

@MainActor
final class A3895ChatLimitTests: XCTestCase {
    func test_a3895_manualWaitNeedsConsentAndKeepsTheChatDraft() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-usage-move"])
        let home = Sim.element(app, "home.menu")
        let menu = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || menu.isHittable }
        (home.isHittable ? home : menu).tap()
        let field = Sim.wait(app, "drawer.search")
        field.tap()
        field.typeText("Check standings")
        let scheduled = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "drawer.result.fixture.", "Check standings")).firstMatch
        XCTAssertTrue(scheduled.waitForExistence(timeout: 10))
        scheduled.tap()
        let status = Sim.wait(app, "chat.limit.status")
        XCTAssertTrue(status.label.contains("resets at") && status.label.contains("Automatically restart at"), status.label)
        XCTAssertFalse(Sim.element(app, "chat.limit.choose").exists)
        Sim.wait(app, "chat.title").tap()
        let manual = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "chat.tab.", "Review the export")).firstMatch
        XCTAssertTrue(manual.waitForExistence(timeout: 10))
        manual.tap()
        let choose = Sim.wait(app, "chat.limit.choose")
        XCTAssertTrue(choose.label.contains("Claude account c") && choose.label.contains("Review the export"))
        let draft = "Keep this chat draft"
        let composer = Sim.wait(app, "composer.text")
        composer.tap()
        app.typeText(draft)
        Sim.until(10, "Account action and draft are both usable") { choose.isHittable && composer.isHittable }
        Sim.shot("chat-wait-account-choice")
        choose.tap()
        Sim.wait(app, "needsYou.limit.continue")
        Sim.wait(app, "chat.limit.back").tap()
        Sim.until(10, "Closing makes no change") {
            choose.isHittable && composer.value as? String == draft
        }
        choose.tap()
        let option = Sim.wait(app, "needsYou.limit.continue")
        XCTAssertTrue(option.label.contains("Claude account b"))
        option.tap()
        let confirm = app.alerts.buttons["Go on with account Claude account b"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 10))
        for text in ["Review the export", "Standings review", "Home Mac", "Claude account c", "retry", "default account"] {
            XCTAssertTrue(app.alerts.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch.exists, text)
        }
        confirm.tap()
        Sim.until(20, "Same chat with original unsent text") {
            composer.isHittable && composer.value as? String == draft &&
                !choose.exists && !Sim.element(app, "usage.wait.context").exists
        }
        menu.tap()
        Sim.wait(app, "drawer.settings").tap()
        let usage = Sim.wait(app, "settings.usage")
        for _ in 0..<4 where !usage.isHittable { app.swipeUp() }
        usage.tap()
        let summary = Sim.wait(app, "usage.wait.summary")
        XCTAssertTrue(summary.label.contains("1 chat waits") && summary.label.contains("1 automatic restart"), summary.label)
        XCTAssertTrue(Sim.wait(app, "usage.wait.toggle").label.contains("Check standings"))
    }
}
