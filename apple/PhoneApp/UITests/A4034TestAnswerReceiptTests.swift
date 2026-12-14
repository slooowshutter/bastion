import XCTest

@MainActor
final class A4034TestAnswerReceiptTests: XCTestCase {
    func test_a4034_confirmedTestLeavesADismissibleReceipt() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture"])
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || chat.isHittable }
        (home.isHittable ? home : chat).tap()
        Sim.wait(app, "drawer.needsYou").tap()
        Sim.wait(app, "needsYou.filter.test").tap()
        let id = "needsYou.test.fixture.ws-admin.charts"
        let works = Sim.element(app, id + ".works")
        for _ in 0..<5 where !works.isHittable { app.swipeUp() }
        XCTAssertFalse(Sim.element(app, "needsYou.response").exists)
        works.tap()
        let banner = Sim.wait(app, "needsYou.response")
        Sim.until(15, "Only the accepted test leaves the list") {
            !Sim.element(app, id).exists && banner.isHittable
        }
        XCTAssertTrue(banner.label.contains("Test answer sent to the workspace."))
        Sim.shot("needs-you-confirmed-test")
        banner.tap()
        Sim.until(10, "Receipt dismissed") { !banner.exists }
        XCTAssertFalse(Sim.element(app, id).exists)
    }
}
