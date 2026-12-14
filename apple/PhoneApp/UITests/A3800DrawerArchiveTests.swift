import XCTest

@MainActor
final class A3800DrawerArchiveTests: XCTestCase {
    func test_a3800_foldAndOpenStayReadOnlyThenRestoreWithExplicitConfirmation() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture"])
        let home = Sim.element(app, "home.menu")
        let menu = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || menu.isHittable }
        (home.isHittable ? home : menu).tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        let approval = Sim.wait(app, "approval.allow")
        let composer = Sim.wait(app, "composer.text")
        let draft = "Keep the pending review"
        composer.tap()
        app.typeText(draft)
        menu.tap()
        let search = Sim.wait(app, "drawer.search")
        search.tap()
        search.typeText("people challenge")
        let work = Sim.wait(app, "drawer.workspace.fixture.ws-cap")
        let fold = Sim.element(app, "drawer.archived.toggle")
        XCTAssertFalse(fold.exists)
        let from = work.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5))
        let to = work.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.5))
        from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.3)
        Sim.wait(app, "archive.review")
        Sim.wait(app, "archive.confirm").tap()
        let archive = app.alerts.buttons["Archive workspace"].firstMatch
        XCTAssertTrue(archive.waitForExistence(timeout: 10))
        archive.tap()
        let undo = Sim.wait(app, "archive.undo")
        Sim.until(15, "Undo expires over the original chat") { !undo.exists && menu.isHittable }
        func reveal(_ item: XCUIElement) {
            let list = app.scrollViews.containing(.button, identifier: "drawer.archived.toggle").firstMatch
            XCTAssertTrue(list.waitForExistence(timeout: 10))
            for _ in 0..<6 where !item.isHittable { list.swipeUp() }
            XCTAssertTrue(item.isHittable)
        }
        menu.tap()
        reveal(fold)
        XCTAssertEqual(fold.label, "Archived, 1")
        let restore = Sim.element(app, "drawer.restore.fixture.ws-cap")
        XCTAssertFalse(restore.exists)
        Sim.wait(app, "drawer.archived").tap()
        Sim.wait(app, "archive.restore.fixture.ws-cap")
        Sim.wait(app, "archive.close").tap()
        Sim.until(15, "Back in the same chat") { menu.isHittable }
        menu.tap()
        reveal(fold)
        fold.tap()
        reveal(restore)
        let header = Sim.wait(app, "drawer.archived.project")
        XCTAssertTrue(header.label.contains("Home Mac") && header.label.contains("bastion"), header.label)
        Sim.shot("drawer-inline-archive")
        restore.tap()
        let cancel = app.alerts.buttons["Cancel"].firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 10))
        cancel.tap()
        Sim.until(10, "Cancel keeps the same archive") { restore.isHittable && fold.label == "Archived, 1" }
        restore.tap()
        let confirm = app.alerts.buttons["Restore"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 10))
        XCTAssertTrue(app.alerts.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "bern/remove-member-cap")).firstMatch.exists)
        confirm.tap()
        Sim.until(15, "Restored by the selected Mac") { fold.exists && fold.label == "Archived, 0" && !restore.exists }
        search.tap()
        search.typeText("people challenge")
        Sim.until(10, "Only active workspaces are searched") { !fold.exists && work.exists }
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.32)).tap()
        Sim.until(15, "Drawer dismissed and original chat visible") {
            !search.exists && menu.exists && menu.isHittable && composer.exists && composer.isHittable &&
                approval.exists && !approval.frame.isEmpty && app.frame.intersects(approval.frame)
        }
        Sim.until(15, "The original draft and approval still wait") {
            approval.isHittable && composer.value as? String == draft
        }
    }
}
