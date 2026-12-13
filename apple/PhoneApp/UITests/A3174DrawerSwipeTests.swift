import XCTest

@MainActor
final class A3174DrawerSwipeTests: XCTestCase {
    private let workspace = "drawer.workspace.fixture.ws-tie"

    private func ready(_ app: XCUIApplication, _ id: String) -> Bool {
        let element = Sim.element(app, id)
        return element.exists && element.isHittable
    }

    private func openDrawer(_ app: XCUIApplication) {
        Sim.until(30, "Dashboard or last chat") {
            self.ready(app, "home.menu") || self.ready(app, "chat.menu")
        }
        Sim.wait(app, ready(app, "home.menu") ? "home.menu" : "chat.menu").tap()
        Sim.until(10, "workspace row is ready") { self.ready(app, self.workspace) }
    }

    private func launch() -> XCUIApplication {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture"])
        openDrawer(app)
        return app
    }

    private func slide(_ row: XCUIElement, _ start: CGFloat, _ end: CGFloat) {
        let from = row.coordinate(withNormalizedOffset: CGVector(dx: start, dy: 0.5))
        let to = row.coordinate(withNormalizedOffset: CGVector(dx: end, dy: 0.5))
        from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.3)
    }

    func test_a3174_pinButtonFullSwipeAndCloseOutsideTheRow() {
        let app = launch()
        let row = Sim.wait(app, workspace)
        slide(row, 0.15, 0.50)
        let pin = Sim.wait(app, "drawer.swipe.pin")
        let original = pin.label
        XCTAssertTrue(["Pin", "Unpin"].contains(original))
        Sim.shot("workspace-pin")
        pin.tap()
        Sim.until(10, "the pin button closes") { !pin.exists && row.isHittable }
        slide(row, 0.15, 0.50)
        XCTAssertEqual(Sim.wait(app, "drawer.swipe.pin").label, original == "Pin" ? "Unpin" : "Pin")
        slide(row, 0.08, 0.72)
        Sim.until(10, "a full swipe restores the original pin state") { !pin.exists && row.isHittable }
        slide(row, 0.15, 0.50)
        XCTAssertEqual(Sim.wait(app, "drawer.swipe.pin").label, original)
        slide(Sim.wait(app, "drawer.dashboard"), 0.95, 0.05)
        Sim.until(10, "swiping outside the workspace closes the drawer") {
            self.ready(app, "home.menu") || self.ready(app, "chat.menu")
        }
    }

    func test_a3174_moreOpensTheSameWorkspaceTools() {
        let app = launch()
        let row = Sim.wait(app, workspace)
        slide(row, 0.80, 0.42)
        Sim.wait(app, "drawer.swipe.archive")
        Sim.shot("workspace-swipe")
        Sim.wait(app, "drawer.swipe.more").tap()
        Sim.wait(app, "drawer.workspace.terminal").tap()
        Sim.wait(app, "screen.terminal")
        Sim.wait(app, "back").tap()
        Sim.wait(app, "screen.chat")
    }

    func test_a3174_fullLeftSwipeOffersOnlyArchiveReviewAndCancel() {
        let app = launch()
        slide(Sim.wait(app, workspace), 0.95, 0.05)
        Sim.wait(app, "sheet.archive")
        XCTAssertFalse(Sim.element(app, "archive.undo").exists)
        Sim.wait(app, "archive.close").tap()
        openDrawer(app)
        let chat = Sim.element(app, "drawer.chat.tab-rule")
        if !chat.exists { app.buttons["Show chats"].firstMatch.tap() }
        Sim.wait(app, "drawer.chat.tab-rule")
        app.buttons["Hide chats"].firstMatch.tap()
        Sim.until(10, "chat list collapses") { !chat.exists }
        Sim.wait(app, workspace).tap()
        Sim.wait(app, "screen.chat")
    }
}
