import XCTest

@MainActor
final class A3229DrawerStagesTests: XCTestCase {
    func test_a3229_swipeFoldAndFindMergedWork() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture"])
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || chat.isHittable }
        Sim.wait(app, home.isHittable ? "home.menu" : "chat.menu").tap()
        let stages = app.segmentedControls.buttons["Stages"].firstMatch
        XCTAssertTrue(stages.waitForExistence(timeout: 10))
        XCTAssertFalse(Sim.element(app, "drawer.stage.Needs you").exists)
        stages.tap()
        let needs = Sim.wait(app, "drawer.stage.Needs you")
        XCTAssertTrue(needs.label.contains("Needs you"), needs.label)
        Sim.shot("drawer-stages")

        let waiting = Sim.wait(app, "drawer.workspace.fixture.ws-tie")
        let from = waiting.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.5))
        let to = waiting.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.3)
        Sim.wait(app, "drawer.swipe.pin")
        let merged = Sim.element(app, "drawer.stage.Merged")
        for _ in 0..<3 where !merged.isHittable { app.swipeUp() }
        XCTAssertTrue(merged.isHittable)
        let challenge = Sim.element(app, "drawer.workspace.fixture.ws-cap")
        XCTAssertFalse(challenge.exists)
        merged.tap()
        Sim.until(10, "Merged opens") { challenge.exists }
        Sim.shot("drawer-merged")
        merged.tap()
        Sim.until(10, "Merged closes") { !challenge.exists }

        let search = Sim.wait(app, "drawer.search")
        search.tap()
        search.typeText("people challenge")
        Sim.until(10, "a search reveals a folded result") { challenge.isHittable }
        XCTAssertFalse(Sim.element(app, "drawer.swipe.pin").exists)
        challenge.tap()
        Sim.wait(app, "screen.chat")
    }
}
