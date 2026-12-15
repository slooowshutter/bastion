import XCTest

@MainActor
final class A4084HomeTestTests: XCTestCase {
    func test_a4084_reviewAndMarkWorksWithoutLeavingHome() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture"])
        let home = Sim.element(app, "home.menu")
        let menu = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || menu.isHittable }
        if !home.isHittable {
            menu.tap()
            Sim.wait(app, "drawer.dashboard").tap()
        }
        let id = "home.test.fixture.ws-admin.charts"
        let review = Sim.element(app, id + ".review")
        let more = Sim.element(app, "home.needsYou.more")
        let works = Sim.element(app, id + ".works")
        Sim.until(20, "Test preview or list expansion") { review.exists || more.exists }
        if !review.exists {
            reveal(more, in: app)
            more.tap()
        }
        Sim.wait(app, id + ".review")
        reveal(review, in: app)
        XCTAssertFalse(works.exists)
        review.tap()
        Sim.wait(app, id + ".works")
        XCTAssertTrue(Sim.wait(app, id + ".step.3").label.contains("Switch the range to 30 days"))
        XCTAssertTrue(Sim.wait(app, id + ".expect").label.contains("Three charts load in under a second"))
        XCTAssertFalse(Sim.element(app, id + ".open").exists)
        XCTAssertFalse(Sim.element(app, "needsYou.response").exists)
        reveal(works, in: app)
        Sim.shot("home-test-review")
        works.tap()
        let receipt = Sim.wait(app, "needsYou.response")
        Sim.until(15, "Only the accepted test leaves Home") {
            home.isHittable && !review.exists && !works.exists && receipt.isHittable
        }
        XCTAssertTrue(receipt.label.contains("Test answer sent to the workspace."))
        receipt.tap()
        Sim.until(10, "Receipt dismissed") { !receipt.exists }
        home.tap()
        Sim.wait(app, "drawer.needsYou").tap()
        Sim.wait(app, "needsYou.filter.test").tap()
        Sim.wait(app, "needsYou.test.fixture.ws-admin.light")
        XCTAssertFalse(Sim.element(app, "needsYou.test.fixture.ws-admin.charts").exists)
        XCTAssertFalse(receipt.exists)
    }

    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<5 where !element.isHittable {
            if element.frame.midY < app.frame.midY { app.swipeDown() } else { app.swipeUp() }
        }
        XCTAssertTrue(element.isHittable)
    }
}
