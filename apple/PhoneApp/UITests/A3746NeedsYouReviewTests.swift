import XCTest

@MainActor
final class A3746NeedsYouReviewTests: XCTestCase {
    func test_a3746_waitingOnReviewOpensOnlyShipAndKeepsTheApprovalAndDraft() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-review-mark", "--fixture-before-request"])
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || chat.isHittable }
        (home.isHittable ? home : chat).tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        Sim.wait(app, "approval.allow")
        let composer = Sim.wait(app, "composer.text")
        let draft = "Keep the review separate"
        composer.tap()
        app.typeText(draft)
        chat.tap()
        Sim.wait(app, "drawer.needsYou").tap()
        let command = Sim.wait(app, "needsYou.command").label
        let summary = Sim.wait(app, "needsYou.summary").label
        XCTAssertEqual(Sim.wait(app, "needsYou.shipping").label, "2 ready to ship")
        Sim.wait(app, "needsYou.filter.do").tap()
        let review = Sim.wait(app, "needsYou.review.fixture.ws-admin")
        XCTAssertTrue(review.label.contains("Admin charts") && review.label.contains("pull request 212"), review.label)
        XCTAssertTrue(review.label.contains("Waits for a review") && review.label.contains("bern/admin-charts"), review.label)
        XCTAssertFalse(Sim.element(app, "needsYou.review.fixture.ws-blend").exists)
        XCTAssertFalse(Sim.element(app, "needsYou.review.fixture.ws-f1").exists)
        for _ in 0..<4 where !review.isHittable { app.swipeUp() }
        Sim.shot("needs-you-waiting-review")
        review.tap()
        Sim.until(15, "Ship reads the selected review") { Sim.element(app, "ship.title").label.contains("#212") }
        XCTAssertFalse(Sim.wait(app, "ship.merge").isEnabled)
        XCTAssertFalse(Sim.element(app, "ship.merged").exists)
        XCTAssertFalse(Sim.element(app, "ship.form").exists)
        Sim.wait(app, "ship.close").tap()
        Sim.wait(app, "needsYou.filter.all").tap()
        let back = Sim.wait(app, "needsYou.before.open")
        for _ in 0..<4 where !back.isHittable { app.swipeDown() }
        XCTAssertEqual(Sim.wait(app, "needsYou.summary").label, summary)
        XCTAssertEqual(Sim.wait(app, "needsYou.command").label, command)
        back.tap()
        Sim.until(15, "Nothing sent or approved") {
            composer.value as? String == draft && Sim.element(app, "approval.allow").isHittable
        }
    }
}
