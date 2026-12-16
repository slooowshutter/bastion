import XCTest

@MainActor
final class A4406NextTestTests: XCTestCase {
    func test_a4406_answerLeavesTheNextTestInReachWithoutOpeningOrAnsweringIt() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture"])
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || chat.isHittable }
        (home.isHittable ? home : chat).tap()
        Sim.wait(app, "drawer.needsYou").tap()
        Sim.wait(app, "needsYou.filter.test").tap()
        let first = "needsYou.test.fixture.ws-admin.charts"
        let next = "needsYou.test.fixture.ws-admin.light"
        let works = Sim.element(app, first + ".works")
        for _ in 0..<5 where !works.isHittable { app.swipeUp() }
        XCTAssertTrue(works.isHittable && works.isEnabled)
        works.tap()
        let later = Sim.element(app, next + ".later")
        Sim.until(15, "The answer is confirmed and the next test heading is visible") {
            !Sim.element(app, first).exists && Sim.element(app, "needsYou.response").isHittable && later.isHittable
        }
        XCTAssertTrue(later.isEnabled)
        XCTAssertTrue(Sim.element(app, next + ".works").isEnabled)
        XCTAssertFalse(Sim.element(app, "sheet.needsYouNote").exists)
        XCTAssertTrue(Sim.element(app, "needsYou.filter.test").isSelected)
    }
}
