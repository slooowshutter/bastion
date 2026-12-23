import XCTest

@MainActor
final class A4525ContinueReplyUITests: XCTestCase {
    func test_a4525_onlyContinueShowsTheNamedChatsRecordedReply() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-agent-turns", "--fixture-chat-previews"])
        let home = Sim.element(app, "home.menu")
        let menu = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || menu.isHittable }
        if !home.isHittable {
            menu.tap()
            Sim.wait(app, "drawer.dashboard").tap()
        }
        let button = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "home.continue.preview.", "Review activity")).firstMatch
        let toggle = Sim.wait(app, "home.workspaces.toggle")
        let line = Sim.element(app, "drawer.reply.line")
        Sim.until(15, "Recorded chat in Continue") { button.exists }
        for _ in 0..<6 where !button.isHittable || button.frame.maxY > app.frame.height * 0.76 {
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.54, dy: 0.76))
            let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.54, dy: 0.52))
            from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.25)
        }
        XCTAssertFalse(line.exists)
        let expected = button.label.contains("Recorded helper") ? "The activity chart is ready to review." : "Recorded run"
        button.tap()
        Sim.until(15, "Checked response for the named chat") { line.exists && line.label.contains(expected) }
        XCTAssertTrue(home.isHittable)
        button.tap()
        Sim.until(10, "Preview hidden") { !line.exists }
        button.tap()
        Sim.until(15, "Another explicit check") { line.exists }
        toggle.tap()
        Sim.until(10, "All workspaces clears the line") { !line.exists && !button.exists }
        toggle.tap()
        Sim.until(10, "Back on Continue with no retained response") { button.exists && !line.exists }
    }
}
