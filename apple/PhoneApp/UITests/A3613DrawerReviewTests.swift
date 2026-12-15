import XCTest

@MainActor
final class A3613DrawerReviewTests: XCTestCase {
    func test_a3613_myGroupsPutsTheReviewOnTheWorkspaceOnlyAndStillOpensChat() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-review-mark"])
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || chat.isHittable }
        (home.isHittable ? home : chat).tap()
        let groups = app.segmentedControls.buttons["My groups"].firstMatch
        XCTAssertTrue(groups.waitForExistence(timeout: 10))
        groups.tap()
        let field = Sim.wait(app, "drawer.search")
        field.tap()
        field.typeText("Admin charts")
        let admin = Sim.wait(app, "drawer.workspace.fixture.ws-admin")
        Sim.until(10, "The review is part of the workspace button") {
            admin.label.contains("Admin charts") && admin.label.contains("In review, pull request 212")
        }
        XCTAssertFalse(Sim.element(app, "drawer.stageAction.fixture/ws-admin").exists)
        Sim.shot("drawer-group-review")
        app.segmentedControls.buttons["Stages"].firstMatch.tap()
        Sim.wait(app, "drawer.stageAction.fixture/ws-admin")
        XCTAssertFalse(admin.label.contains("In review, pull request"))
        app.segmentedControls.buttons["Status"].firstMatch.tap()
        XCTAssertFalse(admin.label.contains("In review, pull request"))
        groups.tap()
        Sim.wait(app, "drawer.clear").tap()
        field.tap()
        field.typeText("F1 realtime")
        let ungrouped = Sim.wait(app, "drawer.workspace.fixture.ws-f1")
        Sim.until(10, "The ungrouped review omits an unrelated repository’s number") {
            ungrouped.label.contains("In review") && !ungrouped.label.contains("208")
        }
        ungrouped.tap()
        Sim.until(15, "The row still opens the workspace chat") {
            Sim.element(app, "chat.title").label.contains("F1 realtime dashboard")
        }
    }
}
