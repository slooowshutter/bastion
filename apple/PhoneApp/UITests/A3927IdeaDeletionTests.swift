import XCTest

@MainActor final class A3927IdeaDeletionTests: XCTestCase {
    func test_a3927_leftSwipeOnlyOffersReviewAndDetailDeletionKeepsTheDraft() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-idea-delete"])
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || chat.isHittable }
        (home.isHittable ? home : chat).tap()
        Sim.wait(app, "drawer.ideas").tap()
        Sim.wait(app, "ideas.filter.ideas").tap()

        let id = "68c33936-b836-4ec9-b221-aeeeb8238287"
        let row = Sim.wait(app, "idea." + id, 30)
        let from = row.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5))
        let to = row.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.5))
        from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.3)
        let remove = Sim.wait(app, "idea.delete." + id)
        XCTAssertFalse(Sim.element(app, "idea.delete.title").exists)
        Sim.shot("idea-delete-swipe")
        remove.tap()
        let title = "Delete “Weekly leagues in FitFight” from Home Mac?"
        XCTAssertEqual(Sim.wait(app, "idea.delete.title").label, title)
        Sim.shot("idea-delete-confirmation")
        Sim.wait(app, "idea.delete.cancel").tap()
        Sim.until(10, "Closed the swipe without deleting") { row.isHittable && !remove.exists }

        let field = Sim.wait(app, "ideas.field")
        let draft = "Check the trail map"
        field.tap()
        field.typeText(draft)
        if !row.isHittable { app.swipeUp() }
        row.tap()
        Sim.wait(app, "idea.build")
        Sim.shot("idea-delete-detail")
        Sim.wait(app, "idea.delete").tap()
        XCTAssertEqual(Sim.wait(app, "idea.delete.title").label, title)
        Sim.wait(app, "idea.delete.confirm").tap()
        XCTAssertEqual(Sim.wait(app, "drawer.savedIdea", 10).label, "Idea deleted")
        Sim.until(10, "Kept the draft and closed only the deleted detail") {
            field.exists && field.value as? String == draft && !row.exists && !Sim.element(app, "idea.title").exists
        }
        Sim.shot("idea-delete-draft")
    }
}
