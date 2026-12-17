import XCTest

@MainActor
final class A4585HomeTestAnswersTests: XCTestCase {
    func test_a4585_explainAFailedTestFromHome() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture"])
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || chat.isHittable }
        if !home.isHittable {
            chat.tap()
            Sim.wait(app, "drawer.dashboard").tap()
        }
        let id = "home.test.fixture.ws-admin.charts."
        let review = Sim.element(app, id + "review")
        let all = Sim.element(app, "home.needsYou.more")
        func reveal(_ button: XCUIElement) {
            for _ in 0..<5 where !button.isHittable {
                if button.frame.midY < app.frame.midY {
                    app.swipeDown()
                } else if app.keyboards.firstMatch.exists {
                    // A full-screen swipe starts inside the keyboard, below Home.
                    let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.82, dy: 0.43))
                    let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.82, dy: 0.2))
                    start.press(forDuration: 0.06, thenDragTo: end)
                } else {
                    app.swipeUp()
                }
            }
            XCTAssertTrue(button.isHittable)
        }
        func tap(_ suffix: String) {
            let button = Sim.wait(app, id + suffix)
            reveal(button)
            button.tap()
        }
        Sim.until(20, "Test review or list expansion") { review.exists || all.exists }
        if !review.exists {
            reveal(all)
            all.tap()
        }
        tap("review")
        Sim.wait(app, id + "works")
        XCTAssertFalse(Sim.element(app, id + "later").exists)
        tap("more")
        Sim.wait(app, id + "delay")
        tap("doesNotWork")
        let send = Sim.wait(app, id + "send")
        XCTAssertFalse(send.isEnabled)
        XCTAssertTrue(Sim.wait(app, id + "hint").label.contains("agent"))
        tap("note")
        app.typeText("No chart appears")
        Sim.until(10, "Valid note enables Send") { send.isEnabled }
        let receipt = Sim.element(app, "needsYou.response")
        XCTAssertFalse(receipt.exists)
        tap("send")
        Sim.until(15, "Only the answered test leaves Home") {
            home.isHittable && !review.exists && !send.exists && receipt.isHittable
        }
        XCTAssertTrue(receipt.label.contains("Test answer sent to the workspace."))
    }
}
