import XCTest

@MainActor
final class A3729NeedsYouShippingTests: XCTestCase {
    func test_a3729_openShipWithoutPublishingAndReturnToThePendingApproval() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-before-request"])
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || chat.isHittable }
        (home.isHittable ? home : chat).tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        Sim.wait(app, "approval.allow")
        let composer = Sim.wait(app, "composer.text")
        let draft = "Check this request first"
        composer.tap()
        app.typeText(draft)
        chat.tap()
        Sim.wait(app, "drawer.needsYou").tap()
        let command = Sim.wait(app, "needsYou.command").label
        let summary = Sim.wait(app, "needsYou.summary").label
        XCTAssertEqual(Sim.wait(app, "needsYou.shipping").label, "2 ready to ship")
        Sim.wait(app, "needsYou.filter.do").tap()
        let proposal = Sim.wait(app, "needsYou.proposal.fixture.ws-images")
        for _ in 0..<4 where !proposal.isHittable { app.swipeUp() }
        XCTAssertTrue(proposal.label.contains("Group image sizes") && proposal.label.contains("Create PR"), proposal.label)
        XCTAssertTrue(Sim.element(app, "needsYou.merge.fixture.ws-glossary").exists)
        XCTAssertFalse(Sim.element(app, "needsYou.proposal.fixture.ws-admin").exists)
        Sim.shot("needs-you-shipping")
        proposal.tap()
        Sim.wait(app, "ship.create")
        XCTAssertFalse(Sim.element(app, "ship.form").exists)
        XCTAssertFalse(Sim.element(app, "ship.merge").exists)
        Sim.wait(app, "ship.close").tap()
        Sim.until(15, "Ship closes to the same unsubmitted proposal") { proposal.isHittable }
        Sim.wait(app, "needsYou.filter.all").tap()
        let back = Sim.wait(app, "needsYou.before.open")
        for _ in 0..<4 where !back.isHittable { app.swipeDown() }
        XCTAssertEqual(Sim.wait(app, "needsYou.summary").label, summary)
        XCTAssertEqual(Sim.wait(app, "needsYou.command").label, command)
        back.tap()
        Sim.until(15, "The original draft and approval remain") {
            composer.value as? String == draft && Sim.element(app, "approval.allow").isHittable
        }
    }
}
