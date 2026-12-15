import XCTest

@MainActor
final class A3713HomeReviewTests: XCTestCase {
    func test_a3713_inspectOnlyTheVerifiedReviewAndKeepTheDraftAndApproval() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-review-mark"])
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || chat.isHittable }
        if !home.isHittable {
            chat.tap()
            Sim.wait(app, "drawer.dashboard").tap()
        }
        let start = Sim.wait(app, "home.start")
        let approval = Sim.wait(app, "needsYou.command").label
        Sim.until(15, "A paired project is ready") { start.isEnabled && start.isHittable }
        start.tap()
        Sim.wait(app, "newWorkspace.target").tap()
        let project = app.buttons["bastion · Home Mac"]
        XCTAssertTrue(project.waitForExistence(timeout: 10))
        project.tap()
        let prompt = Sim.wait(app, "newWorkspace.prompt")
        let draft = "Keep this draft"
        prompt.tap()
        app.typeText(draft)
        Sim.wait(app, "newWorkspace.close").tap()
        Sim.until(10, "The unsent draft stays on Home") { start.isHittable && start.label.contains("draft") }
        let review = Sim.wait(app, "home.review.fixture/ws-admin")
        XCTAssertTrue(review.label.contains("Admin charts"))
        XCTAssertTrue(review.label.contains("pull request 212"))
        XCTAssertFalse(Sim.element(app, "home.review.fixture/ws-f1").exists)
        XCTAssertFalse(Sim.wait(app, "home.row.fixture/ws-f1").label.contains("208"))
        XCTAssertFalse(Sim.element(app, "home.ship.fixture/ws-admin").exists)
        for _ in 0..<4 where !review.isHittable { app.swipeUp() }
        Sim.shot("home-view-review")
        review.tap()
        Sim.until(15, "Ship reads the selected review") { Sim.element(app, "ship.title").label.contains("#212") }
        XCTAssertFalse(Sim.element(app, "ship.merged").exists)
        Sim.wait(app, "ship.close").tap()
        for _ in 0..<4 where !start.isHittable { app.swipeDown() }
        XCTAssertEqual(Sim.wait(app, "needsYou.command").label, approval)
        start.tap()
        Sim.wait(app, "home.start.review")
        XCTAssertEqual(prompt.value as? String, draft)
        Sim.wait(app, "newWorkspace.close").tap()
    }
}
