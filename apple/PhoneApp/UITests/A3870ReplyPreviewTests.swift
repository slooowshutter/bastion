import XCTest

@MainActor
final class A3870ReplyPreviewTests: XCTestCase {
    func test_a3870_previewsStayInsideTheTitleSheetAndKeepTheSelectedChat() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-agent-turns", "--fixture-review-approval", "--fixture-chat-previews"])
        let home = Sim.element(app, "home.menu")
        let menu = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || menu.isHittable }
        (home.isHittable ? home : menu).tap()
        let row = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "drawer.workspace.fixture.", "Review activity")).firstMatch
        Sim.until(20, "Workspace with a recorded helper") { row.exists }
        row.tap()
        let approval = Sim.wait(app, "approval.allow")
        let composer = Sim.wait(app, "composer.text")
        let draft = "Still checking the change"
        composer.tap()
        app.typeText(draft)
        let title = Sim.wait(app, "chat.title")
        title.tap()
        let previews = Sim.wait(app, "chats.previews")
        let line = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "chat.tab.", "The activity chart is ready to review.")).firstMatch
        XCTAssertFalse(line.exists)
        previews.tap()
        Sim.until(20, "Preview of the sibling chat") { line.exists }
        XCTAssertFalse(line.isSelected)
        Sim.shot("recorded-replies")
        previews.tap()
        Sim.until(10, "Hide previews") { !line.exists }
        previews.tap()
        Sim.until(20, "Preview restored by choice") { line.exists }
        Sim.wait(app, "sheet.chats").swipeDown()
        Sim.until(15, "Chat sheet dismissed") { !previews.exists && menu.isHittable && composer.isHittable }
        XCTAssertEqual(composer.value as? String, draft)
        XCTAssertTrue(approval.exists)
        title.tap()
        Sim.wait(app, "chats.previews")
        XCTAssertFalse(line.exists)
    }
}
