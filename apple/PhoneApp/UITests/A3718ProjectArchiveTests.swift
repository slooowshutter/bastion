import XCTest

@MainActor
final class A3718ProjectArchiveTests: XCTestCase {
    func test_a3718_foldCancelAndRestoreInTheSelectedProject() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture"])
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || chat.isHittable }
        (home.isHittable ? home : chat).tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        Sim.wait(app, "approval.allow")
        Sim.wait(app, "chat.menu").tap()
        let search = Sim.wait(app, "drawer.search")
        search.tap()
        search.typeText("people challenge")
        let challenge = Sim.wait(app, "drawer.workspace.fixture.ws-cap")
        Sim.until(10, "Archive target") { challenge.isHittable }
        let from = challenge.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5))
        let to = challenge.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.5))
        from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.3)
        Sim.wait(app, "archive.review")
        Sim.wait(app, "archive.confirm").tap()
        let archive = app.alerts.buttons["Archive workspace"].firstMatch
        XCTAssertTrue(archive.waitForExistence(timeout: 10))
        archive.tap()
        Sim.wait(app, "archive.undo")
        Sim.until(15, "Original chat is still selected") { chat.isHittable }
        chat.tap()
        Sim.wait(app, "drawer.rail").tap()
        Sim.wait(app, "rail.project.fixture.proj-fitfight").tap()
        Sim.wait(app, "rail.project.empty")
        let fold = Sim.wait(app, "rail.archived")
        XCTAssertEqual(fold.label, "Archived, 0")
        Sim.wait(app, "rail.project.fixture.proj-fixture").tap()
        Sim.wait(app, "rail.repository")
        Sim.until(10, "The other project has one archive") { fold.exists && fold.label == "Archived, 1" }
        let restore = Sim.element(app, "rail.restore.fixture.ws-cap")
        XCTAssertFalse(restore.exists)
        search.tap()
        search.typeText("people challenge")
        XCTAssertFalse(fold.exists)
        XCTAssertFalse(restore.exists)
        XCTAssertFalse(challenge.exists)
        Sim.wait(app, "drawer.clear").tap()
        Sim.shot("rail-archive-search-cleared")
        // Leave search through the rail so the keyboard is never the swipe target.
        Sim.wait(app, "rail.back").tap()
        Sim.until(10, "Search loses focus") { !search.exists && !app.keyboards.firstMatch.exists }
        Sim.wait(app, "rail.project.fixture.proj-fixture").tap()
        Sim.until(10, "The project is back without a keyboard") { fold.exists && !app.keyboards.firstMatch.exists }
        func reveal(_ item: XCUIElement, shot: String) {
            let list = app.scrollViews.containing(.button, identifier: "rail.archived").firstMatch
            XCTAssertTrue(list.waitForExistence(timeout: 10))
            for _ in 0..<6 where !item.isHittable { list.swipeUp() }
            Sim.shot(shot)
            XCTAssertTrue(item.isHittable)
        }
        reveal(fold, shot: "rail-archive-fold")
        fold.tap()
        reveal(restore, shot: "rail-archived")
        restore.tap()
        let cancel = app.alerts.buttons["Cancel"].firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 10))
        cancel.tap()
        Sim.until(10, "Cancel leaves the archive available") { restore.isHittable }
        restore.tap()
        let confirm = app.alerts.buttons["Restore"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 10))
        XCTAssertTrue(app.alerts.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "bern/remove-member-cap")).firstMatch.exists)
        confirm.tap()
        Sim.until(15, "The live archive group is now empty") {
            fold.exists && fold.label == "Archived, 0" && !restore.exists
        }
        search.tap()
        search.typeText("people challenge")
        Sim.until(10, "The restored workspace is searchable again") { challenge.exists }
        Sim.wait(app, "rail.back").tap()
        Sim.until(10, "Back leaves the rail only") { Sim.element(app, "rail.home").isHittable && !search.exists }
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.35)).tap()
        Sim.until(10, "The approval still needs the owner") { Sim.element(app, "approval.allow").isHittable }
    }
}
