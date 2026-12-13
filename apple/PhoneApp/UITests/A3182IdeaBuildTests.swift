import XCTest

@MainActor
final class A3182IdeaBuildTests: XCTestCase {
    func test_a3182_fullSwipeShowsOnlyTheReviewButtonAndCancelKeepsTheIdea() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture"])
        Sim.until(30, "Dashboard or last chat") {
            Sim.element(app, "screen.home").exists || Sim.element(app, "chat.menu").exists
        }
        Sim.wait(app, Sim.element(app, "screen.home").exists ? "home.menu" : "chat.menu").tap()
        Sim.wait(app, "drawer.ideas").tap()
        Sim.wait(app, "ideas.filter.ideas").tap()

        let id = "68c33936-b836-4ec9-b221-aeeeb8238287"
        let row = Sim.wait(app, "idea.\(id)", 30)
        let from = row.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5))
        let to = row.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5))
        from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.3)
        let build = Sim.wait(app, "idea.build.\(id)")
        XCTAssertFalse(Sim.element(app, "sheet.build").exists)
        XCTAssertFalse(Sim.element(app, "drawer.ideas").exists)
        Sim.shot("idea-swipe")
        build.tap()
        Sim.wait(app, "sheet.build")
        XCTAssertTrue(Sim.wait(app, "build.source").label.contains("Weekly leagues in FitFight"))
        Sim.wait(app, "build.cancel").tap()
        Sim.until(10, "back on the closed row") { row.isHittable && !build.exists }
        row.tap()
        Sim.wait(app, "screen.idea")
        Sim.wait(app, "back").tap()
        Sim.wait(app, "ideas.filter.x").tap()
        let summary = Sim.wait(app, "ideas.bookmarkSummary")
        XCTAssertTrue(summary.label.contains("bookmarks from X"))
        XCTAssertTrue(summary.label.contains("Synced"))
        Sim.shot("bookmarks-summary")
    }
}
