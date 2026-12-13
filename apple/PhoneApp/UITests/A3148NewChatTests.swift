import XCTest

@MainActor
final class A3148NewChatTests: XCTestCase {
    func test_a3148_pencilOpensEmptyChatAndSendsOneStarter() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--setup-failed"])
        Sim.until(30, "Dashboard or last chat") {
            Sim.element(app, "home.menu").exists || Sim.element(app, "chat.menu").exists
        }
        let menu = Sim.element(app, "home.menu").exists ? "home.menu" : "chat.menu"
        Sim.wait(app, menu).tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        let pencil = Sim.wait(app, "chat.compose", 15)
        Sim.until(10, "new chats are available") { pencil.isEnabled && pencil.isHittable }
        pencil.tap()
        let prompt = "Review the changes on this branch"
        let review = app.buttons[prompt]
        XCTAssertTrue(review.waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["Run the tests and fix what fails"].exists)
        XCTAssertTrue(app.buttons["Write the PR description"].exists)
        Sim.shot("new-chat-starts")
        Sim.until(10, "a prompt can be sent") { review.isEnabled && review.isHittable }
        review.tap()
        Sim.until(15, "the owner prompt appears in place of quick starts") {
            !review.exists && app.staticTexts.matching(NSPredicate(format: "label == %@", prompt)).count == 1
        }
        Sim.shot("new-chat-sent")
    }
}
