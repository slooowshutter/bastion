import XCTest

@MainActor
final class A3193FixtureArchiveTests: XCTestCase {
    private func challenge(_ app: XCUIApplication) -> XCUIElement {
        let field = Sim.wait(app, "drawer.search")
        let row = Sim.element(app, "drawer.workspace.fixture.ws-cap")
        if !row.exists || !row.isHittable {
            if Sim.element(app, "drawer.clear").exists { Sim.wait(app, "drawer.clear").tap() }
            field.tap()
            field.typeText("people challenge")
        }
        Sim.until(10, "the challenge workspace is in the drawer") { row.exists && row.isHittable }
        return row
    }

    func test_a3193_confirmArchiveThenUndoReturnsTheSameWorkspace() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture"])
        Sim.until(30, "Dashboard or last chat") {
            Sim.element(app, "home.menu").isHittable || Sim.element(app, "chat.menu").isHittable
        }
        Sim.wait(app, Sim.element(app, "home.menu").isHittable ? "home.menu" : "chat.menu").tap()
        challenge(app).tap()
        Sim.wait(app, "chat.menu").tap()
        let row = challenge(app)
        let from = row.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5))
        let to = row.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.5))
        from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.3)
        Sim.wait(app, "archive.review")
        Sim.wait(app, "archive.confirm").tap()
        let archive = app.alerts.buttons["Archive workspace"].firstMatch
        XCTAssertTrue(archive.waitForExistence(timeout: 10))
        XCTAssertFalse(Sim.element(app, "archive.undo").exists)
        XCTAssertTrue(app.alerts.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "50+ people challenge")).firstMatch.exists)
        archive.tap()

        Sim.wait(app, "archive.undo").tap()
        let restore = app.alerts.buttons["Restore"].firstMatch
        XCTAssertTrue(restore.waitForExistence(timeout: 10))
        XCTAssertTrue(app.alerts.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "bern/remove-member-cap")).firstMatch.exists)
        restore.tap()
        Sim.until(10, "Dashboard returns from the archived chat") { Sim.element(app, "home.menu").isHittable }
        Sim.wait(app, "home.menu").tap()
        challenge(app).tap()
        Sim.wait(app, "screen.chat")
        XCTAssertFalse(Sim.element(app, "archive.undo").exists)
    }
}
