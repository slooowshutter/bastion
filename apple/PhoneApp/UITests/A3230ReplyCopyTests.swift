import XCTest

@MainActor
final class A3230ReplyCopyTests: XCTestCase {
    func test_a3230_copyConfirmsWithoutSendingOrAnswering() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture"])
        let home = Sim.element(app, "home.menu")
        let menu = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || menu.isHittable }
        (home.isHittable ? home : menu).tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        Sim.wait(app, "approval.dock")
        let copy = Sim.element(app, "reply.copy.turn-t1")
        for _ in 0..<4 where !copy.isHittable { app.swipeDown() }
        XCTAssertTrue(copy.isHittable)
        XCTAssertEqual(copy.label, "Copy reply")
        copy.tap()
        Sim.until(5, "Copied confirmation") { copy.label == "Copied" }
        Sim.shot("copy-reply")
        Sim.until(10, "Copy ready again") { copy.label == "Copy reply" }
        XCTAssertTrue(Sim.element(app, "approval.dock").exists)
    }
}
