import XCTest

@MainActor
final class A4420BuildReceiptSimTests: XCTestCase {
    func test_a4420_receiptOutlastsToastAndDismissesOnTheSameIdeaAtLargeText() {
        continueAfterFailure = false
        let app = Sim.launch([
            "--fixture", "--fixture-build-receipt",
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"
        ])
        let home = Sim.element(app, "home.menu")
        let menu = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || menu.isHittable }
        (home.isHittable ? home : menu).tap()
        Sim.wait(app, "drawer.ideas").tap()
        Sim.wait(app, "ideas.filter.ideas").tap()
        let row = Sim.wait(app, "idea.68c33936-b836-4ec9-b221-aeeeb8238287")
        for _ in 0..<4 where !row.isHittable { app.swipeUp(velocity: .slow) }
        row.tap()
        let build = Sim.wait(app, "idea.build")
        build.tap()
        let note = Sim.wait(app, "build.note")
        if !note.isHittable { app.swipeUp() }
        note.tap()
        note.typeText("Keep the change local.")
        let start = Sim.wait(app, "build.start")
        Sim.until(10, "Start above the keyboard") { start.isHittable }
        start.tap()

        let dismiss = Sim.wait(app, "build.started.dismiss")
        let open = Sim.wait(app, "build.started.chat")
        let asks = Sim.wait(app, "build.started.asks")
        Sim.until(10, "All receipt actions are reachable") { dismiss.isHittable && open.isHittable && asks.isHittable }
        XCTAssertEqual(dismiss.label, "Dismiss build receipt")
        Sim.never(7, "Receipt timed out or opened a chat on its own") { !open.exists || menu.isHittable }
        Sim.shot("a4420-receipt-large-text")
        dismiss.tap()
        Sim.until(10, "Dismissed without leaving the idea") {
            build.isHittable && !dismiss.exists && !open.exists && !asks.exists
        }
        XCTAssertFalse(menu.isHittable)
    }
}
