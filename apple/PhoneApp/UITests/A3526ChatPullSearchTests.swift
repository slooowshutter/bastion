import XCTest

@MainActor
final class A3526ChatPullSearchTests: XCTestCase {
    private func ready() -> XCUIApplication {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--setup-failed"])
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.exists || chat.exists }
        (home.exists ? home : chat).tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        let composer = Sim.wait(app, "composer.attach")
        Sim.until(15, "Live chat") { composer.isEnabled && composer.isHittable }
        return app
    }

    private func pull(_ title: XCUIElement, below: CGFloat = 0, by distance: CGFloat) {
        let start = title.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .withOffset(CGVector(dx: 0, dy: below))
        let end = start.withOffset(CGVector(dx: 0, dy: distance))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.3)
    }

    func test_a3526_titleLiftCancelTapAndTranscriptAtTop() {
        let app = ready()
        let title = Sim.wait(app, "chat.title")
        pull(title, by: 55)
        XCTAssertFalse(Sim.element(app, "commands.cancel").exists)
        XCTAssertFalse(Sim.element(app, "sheet.chats").exists)
        pull(title, by: 150)
        Sim.wait(app, "commands.search")
        Sim.wait(app, "commands.cancel").tap()
        Sim.until(10, "One cancel returns to chat") { title.isHittable && !app.keyboards.firstMatch.exists }
        title.tap()
        Sim.wait(app, "chat.tab.tab-review").tap()
        Sim.until(10, "Short transcript") { title.isHittable && title.label.contains("Review before merge") }
        pull(title, below: 110, by: 150)
        Sim.wait(app, "commands.search")
        Sim.wait(app, "commands.cancel").tap()
        Sim.until(10, "The original tab is still selected") { title.isHittable && title.label.contains("Review before merge") }
    }

    func test_a3526_scrollingBackThroughAnApprovalTranscriptKeepsTheChatOpen() {
        let app = ready()
        Sim.wait(app, "approval.dock")
        let title = Sim.wait(app, "chat.title")
        let steps = Sim.wait(app, "chat.steps")
        let original = steps.frame.minY
        pull(title, below: 110, by: 150)
        Sim.until(10, "The transcript scrolls toward earlier messages") { steps.frame.minY > original }
        XCTAssertFalse(Sim.element(app, "commands.cancel").exists)
        XCTAssertTrue(Sim.element(app, "approval.allow").isHittable)
    }

    func test_a3526_theKeyboardKeepsTheDraftAndSearchButtonWorks() {
        let app = ready()
        let field = Sim.wait(app, "composer.text")
        field.tap()
        let draft = "Keep this"
        app.typeText(draft)
        pull(Sim.wait(app, "chat.title"), by: 150)
        XCTAssertFalse(Sim.element(app, "commands.cancel").exists)
        XCTAssertEqual(field.value as? String, draft)
        Sim.wait(app, "chat.commands").tap()
        Sim.wait(app, "commands.cancel").tap()
        Sim.until(10, "Draft still present") { field.isHittable && field.value as? String == draft }
    }
}
