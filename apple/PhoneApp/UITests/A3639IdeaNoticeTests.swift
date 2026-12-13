import XCTest

@MainActor final class A3639IdeaNoticeTests: XCTestCase {
    func test_a3639_ordinarySaveShowsOneConfirmationAndKeepsTheIdea() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture"])
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || chat.isHittable }
        (home.isHittable ? home : chat).tap()
        Sim.wait(app, "drawer.ideas").tap()
        Sim.wait(app, "ideas.filter.ideas").tap()
        let field = Sim.wait(app, "ideas.field")
        let text = "Trail maps for tomorrow"
        field.tap()
        field.typeText(text + "\n")
        let notice = Sim.wait(app, "drawer.savedIdea", 10)
        XCTAssertEqual(notice.label, "Saved “\(text)” to Ideas")
        Sim.shot("ideas-typed-saved")
        XCTAssertTrue(notice.waitForNonExistence(timeout: 10))
        let rows = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", text))
        Sim.until(10, "One saved row") { rows.count == 1 && !rows.firstMatch.label.contains("Not sent yet") }
    }
}
