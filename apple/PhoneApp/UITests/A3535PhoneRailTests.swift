import XCTest

@MainActor
final class A3535PhoneRailTests: XCTestCase {
    private func ready() -> XCUIApplication {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--setup-failed"])
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.exists || chat.exists }
        (home.exists ? home : chat).tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        let composer = Sim.wait(app, "composer.attach")
        Sim.until(15, "Live chat") { composer.isEnabled && composer.isHittable }
        return app
    }

    private func swipe(_ app: XCUIApplication, by distance: CGFloat) {
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: distance > 0 ? 0.03 : 0.75, dy: 0.27))
        let end = start.withOffset(CGVector(dx: distance, dy: 0))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.3)
    }

    func test_a3535_shortSwipeShowsCurrentProjectAndScopedSearch() {
        let app = ready()
        swipe(app, by: 105)
        let badge = Sim.wait(app, "rail.project.fixture.proj-fixture")
        XCTAssertTrue(badge.label.contains("bastion"))
        XCTAssertTrue(badge.isSelected)
        XCTAssertFalse(Sim.element(app, "drawer.search").exists)
        Sim.until(5, "rail-menu") {
            !Sim.element(app, "chat.menu").exists && !Sim.element(app, "drawer.settings").exists
        }
        XCTAssertFalse(Sim.element(app, "chat.menu").exists)
        XCTAssertFalse(Sim.element(app, "drawer.settings").exists)
        Sim.shot("rail-current")
        badge.tap()
        XCTAssertTrue(Sim.wait(app, "rail.title").label.contains("bastion"))
        Sim.wait(app, "drawer.workspace.fixture.ws-tie")
        Sim.wait(app, "drawer.search").tap()
        app.typeText("badge cop")
        Sim.wait(app, "drawer.result.fixture.ws-tie.tab-badge")
        Sim.shot("rail-matches")
        Sim.wait(app, "rail.all").tap()
        Sim.wait(app, "drawer.dashboard")
        Sim.wait(app, "drawer.rail").tap()
        Sim.wait(app, "rail.home")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.35)).tap()
        Sim.until(10, "Outside tap restores chat") { Sim.element(app, "chat.menu").isHittable }
        XCTAssertFalse(Sim.element(app, "rail.settings").exists)
    }

    func test_a3535_longSwipeShowsFullDrawerAndRailButtonNavigatesDirectly() {
        let app = ready()
        swipe(app, by: 270)
        Sim.wait(app, "drawer.search")
        Sim.wait(app, "drawer.dashboard")
        XCTAssertFalse(Sim.element(app, "rail.home").exists)
        Sim.wait(app, "drawer.rail").tap()
        Sim.wait(app, "rail.needs").tap()
        Sim.wait(app, "screen.needsYou")
        XCTAssertFalse(Sim.element(app, "rail.ideas").exists)
        XCTAssertFalse(Sim.element(app, "drawer.search").exists)
    }

    func test_a3535_swipingBackFromTheRailPreservesTheCurrentDraft() {
        let app = ready()
        let field = Sim.wait(app, "composer.text")
        field.tap()
        let draft = "Keep this draft"
        app.typeText(draft)
        swipe(app, by: 105)
        Sim.wait(app, "rail.home")
        swipe(app, by: -105)
        Sim.until(10, "Left swipe restores the draft") { field.isHittable && field.value as? String == draft }
        XCTAssertFalse(Sim.element(app, "rail.settings").exists)
    }
}
