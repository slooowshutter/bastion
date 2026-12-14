import XCTest

@MainActor
final class A3949DrawerDoneTests: XCTestCase {
    func test_a3949_finishedWorkFoldsAndSearchReturnFindsItWithoutChangingTheFold() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-review-mark"])
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || chat.isHittable }
        (home.isHittable ? home : chat).tap()
        let groups = app.segmentedControls.buttons["My groups"].firstMatch
        XCTAssertTrue(groups.waitForExistence(timeout: 10))
        groups.tap()
        let done = Sim.element(app, "drawer.done.fixture")
        for _ in 0..<3 where !done.isHittable { app.swipeUp() }
        XCTAssertTrue(done.isHittable)
        XCTAssertTrue(done.label.contains("Done · "), done.label)
        XCTAssertEqual(done.value as? String, "Collapsed")
        let finished = Sim.element(app, "drawer.workspace.fixture.ws-cap")
        XCTAssertFalse(finished.exists)
        done.tap()
        Sim.until(10, "Finished rows expanded") { finished.exists && done.value as? String == "Expanded" }
        Sim.shot("iphone-owner-group-done")
        done.tap()
        Sim.until(10, "Finished rows folded") { !finished.exists && done.value as? String == "Collapsed" }

        let search = Sim.wait(app, "drawer.search")
        search.tap()
        app.typeText("people challenge")
        Sim.until(10, "Search reveals the finished workspace") { finished.isHittable }
        Sim.wait(app, "drawer.clear").tap()
        Sim.until(10, "Search preserved the fold") { !finished.exists && done.value as? String == "Collapsed" }
        search.tap()
        app.typeText("people challenge")
        Sim.until(10, "Search found the workspace again") { finished.isHittable }
        app.typeText("\n")
        let title = Sim.wait(app, "chat.title")
        XCTAssertTrue(title.label.contains("50+ people challenge"), title.label)
    }
}
