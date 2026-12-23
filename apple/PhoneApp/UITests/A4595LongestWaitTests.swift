import XCTest

@MainActor final class A4595LongestWaitTests: XCTestCase {
    func test_a4595_changeRequiresReviewAndAnotherVisitReadsTheSavedWindow() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-usage-wait", "--fixture-reset-default"])
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.exists || chat.exists }
        (home.exists ? home : chat).tap()
        Sim.wait(app, "drawer.settings").tap()
        func tap(_ id: String) {
            let item = Sim.wait(app, id)
            for _ in 0..<12 where !item.isHittable || item.frame.maxY > app.frame.height * 0.86 {
                let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.53, dy: 0.76))
                let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.53, dy: 0.46))
                start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.25)
            }
            XCTAssertTrue(item.isHittable)
            item.tap()
        }
        tap("settings.usage")
        let scope = "usage.window."
        let check = Sim.wait(app, scope + "check")
        let any = Sim.wait(app, scope + "any")
        let short = Sim.wait(app, scope + "5h")
        let day = Sim.wait(app, scope + "24h")
        let message = Sim.element(app, scope + "message")
        XCTAssertTrue(check.label.contains("Personal") && check.label.contains("Home Mac"))
        XCTAssertFalse(any.isEnabled || short.isEnabled || day.isEnabled || any.isSelected)
        tap(scope + "check")
        Sim.until(15, "Checked the original longest wait") { any.isSelected && short.isEnabled && day.isEnabled }
        tap(scope + "24h")
        let review = Sim.wait(app, scope + "review")
        XCTAssertTrue(review.label.contains("Personal") && review.label.contains("Home Mac") && review.label.contains("24 hours"))
        tap(scope + "cancel")
        Sim.until(15, "Cancel leaves the original setting") { any.exists && any.isSelected && short.isEnabled }
        tap(scope + "5h")
        Sim.until(15, "New review shows the selected duration") { review.exists && review.label.contains("5 hours") }
        tap(scope + "save")
        Sim.until(15, "Verified the new value") { short.exists && short.isSelected && message.exists && message.label.contains("5 hours") }
        Sim.wait(app, "usage.done").tap()
        tap("settings.usage")
        Sim.until(15, "Reopening does not assume the previous value") { short.exists && !short.isSelected && !message.exists }
        tap(scope + "check")
        Sim.until(15, "The Mac kept the new value") { short.isSelected && any.isEnabled && day.isEnabled }
        Sim.wait(app, "usage.done").tap()
        Sim.wait(app, "settings.done").tap()
    }
}
