import XCTest

@MainActor
final class A3787WaitingAccountTests: XCTestCase {
    func test_a3787_chooseCancelThenConfirmForOneWaitingChatOnly() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-usage-move"])
        let home = Sim.element(app, "home.menu")
        let menu = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.exists || menu.exists }
        (home.exists ? home : menu).tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        let approval = Sim.wait(app, "approval.allow")
        menu.tap()
        Sim.wait(app, "drawer.settings").tap()
        let usage = Sim.wait(app, "settings.usage")
        for _ in 0..<4 where !usage.isHittable { app.swipeUp() }
        usage.tap()

        let summary = Sim.wait(app, "usage.wait.summary")
        XCTAssertTrue(summary.label.contains("2 chats") && summary.label.contains("1 automatic restart"), summary.label)
        let choose = Sim.wait(app, "usage.wait.choose")
        XCTAssertEqual(app.buttons.matching(identifier: "usage.wait.choose").count, 1)
        XCTAssertTrue(choose.label.contains("Review the export"), choose.label)
        for _ in 0..<2 where !choose.isHittable { app.swipeUp() }
        choose.tap()
        let context = Sim.wait(app, "usage.wait.context")
        XCTAssertTrue(context.label.contains("Home Mac") && context.label.contains("Review the export"), context.label)
        let button = Sim.wait(app, "needsYou.limit.continue")
        XCTAssertTrue(button.label.contains("Claude account b"), button.label)
        Sim.shot("usage-wait-account-choice")
        button.tap()
        let confirm = app.alerts.buttons["Go on with account Claude account b"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 10))
        for text in ["Review the export", "Standings review", "Home Mac", "Claude account c", "retry", "default account"] {
            XCTAssertTrue(app.alerts.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch.exists, text)
        }
        app.alerts.buttons["Cancel"].firstMatch.tap()
        Sim.until(10, "Cancel keeps the available option") { button.isHittable }
        Sim.wait(app, "usage.wait.back").tap()
        Sim.until(10, "Both waiting chats remain") { choose.isHittable && summary.label.contains("2 chats") }
        choose.tap()
        Sim.wait(app, "needsYou.limit.continue").tap()
        XCTAssertTrue(confirm.waitForExistence(timeout: 10))
        confirm.tap()
        Sim.until(20, "Only the scheduled wait remains") {
            !context.exists && !choose.exists && summary.label.contains("1 chat waits") &&
                summary.label.contains("1 automatic restart")
        }
        XCTAssertTrue(Sim.wait(app, "usage.wait.toggle").label.contains("Check standings"))
        Sim.wait(app, "usage.done").tap()
        Sim.wait(app, "settings.done").tap()
        Sim.until(15, "Same chat with the original approval still pending") { approval.isHittable }
    }
}
