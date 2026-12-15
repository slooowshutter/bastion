import XCTest

@MainActor
final class A3734ShippingTargetsTests: XCTestCase {
    func test_a3734_sameReviewOnHomeAndNeedsYouPreservesTheDraftAndApproval() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-before-request"])
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || chat.isHittable }
        if !home.isHittable {
            chat.tap()
            Sim.wait(app, "drawer.dashboard").tap()
        }
        let approval = Sim.wait(app, "needsYou.command").label
        let proposal = Sim.wait(app, "home.ship.fixture/ws-images")
        for _ in 0..<4 where !proposal.isHittable { app.swipeUp() }
        proposal.tap()
        Sim.wait(app, "ship.create")
        XCTAssertFalse(Sim.element(app, "ship.form").exists)
        Sim.wait(app, "ship.close").tap()
        func inspect(_ review: XCUIElement) {
            for _ in 0..<4 where !review.isHittable { app.swipeUp() }
            review.tap()
            Sim.until(15, "Ship sees the same confirmed review") { Sim.element(app, "ship.title").label.contains("#205") }
            Sim.wait(app, "ship.merge")
            XCTAssertFalse(Sim.element(app, "ship.merged").exists)
            XCTAssertFalse(app.alerts.firstMatch.exists)
            Sim.wait(app, "ship.close").tap()
        }
        inspect(Sim.wait(app, "home.ship.fixture/ws-glossary"))
        for _ in 0..<4 where !Sim.element(app, "needsYou.command").isHittable { app.swipeDown() }
        XCTAssertEqual(Sim.wait(app, "needsYou.command").label, approval)
        home.tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        Sim.wait(app, "approval.allow")
        let composer = Sim.wait(app, "composer.text")
        let draft = "Keep this feedback"
        composer.tap()
        app.typeText(draft)
        chat.tap()
        Sim.wait(app, "drawer.needsYou").tap()
        Sim.wait(app, "needsYou.filter.do").tap()
        let merge = Sim.wait(app, "needsYou.merge.fixture.ws-glossary")
        XCTAssertTrue(merge.label.contains("#205"), merge.label)
        Sim.shot("needs-you-live-review")
        inspect(merge)
        Sim.wait(app, "needsYou.filter.all").tap()
        Sim.wait(app, "needsYou.before.open").tap()
        Sim.until(15, "No approval or draft was sent") {
            composer.value as? String == draft && Sim.element(app, "approval.allow").isHittable
        }
    }
}
