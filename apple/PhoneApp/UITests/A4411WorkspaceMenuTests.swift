import XCTest

@MainActor
final class A4411WorkspaceMenuTests: XCTestCase {
    private func openDrawer(_ app: XCUIApplication) {
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || chat.isHittable }
        (home.isHittable ? home : chat).tap()
        Sim.wait(app, "drawer.search")
    }

    func test_a4411_longPressShowsTheCurrentReviewWithoutOpeningIt() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-checks-pending"])
        openDrawer(app)
        app.segmentedControls.buttons["Stages"].firstMatch.tap()
        let field = Sim.wait(app, "drawer.search")
        field.tap()
        field.typeText("F1 realtime")
        let row = Sim.wait(app, "drawer.workspace.fixture.ws-f1")
        Sim.until(10, "The current review is available") { row.label.contains("Checks pending") }
        row.press(forDuration: 1.2)
        Sim.wait(app, "drawer.workspace.ship")
        Sim.shot("workspace-review-preview")
        XCTAssertFalse(Sim.element(app, "ship.title").exists)
        XCTAssertFalse(Sim.element(app, "sheet.archive").exists)
    }

    func test_a4411_moreIdentifiesTheWorkspaceAndArchiveStillNeedsConfirmation() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture"])
        openDrawer(app)
        let row = Sim.wait(app, "drawer.workspace.fixture.ws-tie")
        let from = row.coordinate(withNormalizedOffset: CGVector(dx: 0.80, dy: 0.5))
        let to = row.coordinate(withNormalizedOffset: CGVector(dx: 0.42, dy: 0.5))
        from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.3)
        Sim.wait(app, "drawer.swipe.more").tap()
        let heading = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier == %@ OR (label CONTAINS %@ AND label CONTAINS %@)",
            "drawer.workspace.heading", "Standings tie-break", "bern/standings-tie-break")).firstMatch
        XCTAssertTrue(heading.waitForExistence(timeout: 10))
        XCTAssertTrue(heading.label.contains("Home Mac"), heading.label)
        XCTAssertFalse(Sim.element(app, "sheet.archive").exists)
        Sim.shot("workspace-more-details")
        Sim.wait(app, "drawer.workspace.archive").tap()
        Sim.wait(app, "sheet.archive")
        Sim.wait(app, "archive.close").tap()
        openDrawer(app)
        Sim.wait(app, "drawer.workspace.fixture.ws-tie")
        XCTAssertFalse(Sim.element(app, "archive.undo").exists)
    }
}
