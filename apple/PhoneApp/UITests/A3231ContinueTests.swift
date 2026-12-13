import XCTest

@MainActor
final class A3231ContinueTests: XCTestCase {
    func test_a3231_swipeBothWaysAndOpenAnActiveWorkspace() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture"])
        let home = Sim.element(app, "home.menu")
        let menu = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || menu.isHittable }
        if !home.isHittable {
            menu.tap()
            Sim.wait(app, "drawer.dashboard").tap()
        }
        let card = Sim.wait(app, "home.continue.fixture/ws-ide.chat-ws-ide")
        for _ in 0..<4 where !card.isHittable || card.frame.maxY > app.frame.height * 0.76 {
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.54, dy: 0.78))
            let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.54, dy: 0.49))
            from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.3)
        }
        XCTAssertTrue(card.isHittable)
        XCTAssertTrue(card.label.contains("IDE rebuild"))
        Sim.shot("dashboard-continue")
        let y = card.frame.midY / app.frame.height
        let left = app.coordinate(withNormalizedOffset: CGVector(dx: 0.18, dy: y))
        let right = app.coordinate(withNormalizedOffset: CGVector(dx: 0.84, dy: y))
        let next = Sim.element(app, "home.continue.fixture/ws-strava.chat-ws-strava")
        let original = card.frame.minX
        let start = next.frame.minX
        right.press(forDuration: 0.05, thenDragTo: left, withVelocity: .slow, thenHoldForDuration: 0.3)
        Sim.until(5, "The second workspace moves into view") { next.isHittable && next.frame.minX < start }
        Sim.shot("continue-swiped")
        left.press(forDuration: 0.05, thenDragTo: right, withVelocity: .slow, thenHoldForDuration: 0.3)
        Sim.until(5, "Right swipe remains in Continue") {
            card.isHittable && home.isHittable && abs(card.frame.minX - original) < 1
        }
        XCTAssertFalse(Sim.element(app, "drawer.dashboard").isHittable)
        card.tap()
        Sim.wait(app, "screen.chat")
    }
}
