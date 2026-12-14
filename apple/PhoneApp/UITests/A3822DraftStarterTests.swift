import XCTest

@MainActor
final class A3822DraftStarterTests: XCTestCase {
    func test_a3822_editAStarterWithTheCursorAtItsEndWithoutSending() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--setup-failed"])
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.exists || chat.exists }
        (home.exists ? home : chat).tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        let pencil = Sim.wait(app, "chat.compose")
        Sim.until(10, "new chats available") { pencil.isEnabled && pencil.isHittable }
        pencil.tap()
        let review = app.buttons["Review the changes on this branch"]
        Sim.until(15, "one-tap sends available") { review.exists && review.isEnabled }
        let menu = Sim.wait(app, "chat.draft")
        if !menu.isHittable { app.swipeUp() }
        menu.tap()
        Sim.wait(app, "chat.draft.review")
        Sim.wait(app, "chat.draft.tests")
        let explain = Sim.wait(app, "chat.draft.explain")
        XCTAssertEqual(explain.label, "Explain this branch")
        explain.tap()
        let field = Sim.wait(app, "composer.text")
        let prompt = "Explain what this branch changes, in a few lines."
        Sim.until(10, "draft in the composer") { field.value as? String == prompt }
        app.typeText(" Please")
        Sim.until(10, "typing continues at the end") { field.value as? String == prompt + " Please" }
        XCTAssertTrue(review.exists)
        XCTAssertFalse(review.isEnabled)
        XCTAssertFalse(menu.isEnabled)
        XCTAssertFalse(app.staticTexts[prompt].exists)
        Sim.shot("editable-chat-starter")
    }
}
