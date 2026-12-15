import XCTest

@MainActor
final class A3890PinTests: XCTestCase {
    func test_a3890_hostPinReturnsToItsGroupAndKeepsTheOriginalDraftAndApproval() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-workspace-pins"])
        let home = Sim.element(app, "home.menu")
        let menu = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || menu.isHittable }
        (home.isHittable ? home : menu).tap()
        let matches = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "drawer.workspace.fixture.", "Standings tie-break"))
        let row = matches.firstMatch
        let pinned = app.staticTexts["Pinned"].firstMatch
        Sim.until(15, "The Mac already pinned this workspace") { pinned.exists && row.isHittable && matches.count == 1 }
        row.tap()
        Sim.wait(app, "approval.allow")
        let draft = "Keep this draft"
        Sim.wait(app, "composer.text").tap()
        app.typeText(draft)
        menu.tap()
        Sim.wait(app, "drawer.grouping")
        app.buttons["My groups"].firstMatch.tap()
        Sim.until(10, "Pinned row in My groups") { row.isHittable && pinned.exists }
        let start = row.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.5))
        let end = row.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.3)
        let unpin = Sim.wait(app, "drawer.swipe.pin")
        XCTAssertEqual(unpin.label, "Unpin")
        unpin.tap()
        let group = app.staticTexts["League rules · 1"].firstMatch
        Sim.until(15, "The workspace returned to its own group") {
            group.exists && !pinned.exists && row.isHittable && matches.count == 1
        }
        row.press(forDuration: 1)
        let pin = app.buttons["Pin"].firstMatch
        XCTAssertTrue(pin.waitForExistence(timeout: 10))
        pin.tap()
        Sim.until(15, "The workspace appears once above the other groups") {
            !group.exists && pinned.exists && row.isHittable && matches.count == 1
        }
        Sim.shot("workspace-host-pin")
        // The narrow drawer covers the Ideas row almost to the trailing edge.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.32)).tap()
        Sim.until(15, "Pinning did not leave the original chat or answer its approval") {
            let field = Sim.element(app, "composer.text")
            return field.isHittable && field.value as? String == draft && Sim.element(app, "approval.allow").isHittable
        }
    }
}
