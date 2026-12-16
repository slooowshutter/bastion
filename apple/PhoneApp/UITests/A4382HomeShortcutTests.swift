import XCTest

@MainActor final class A4382HomeShortcutTests: XCTestCase {
    func test_a4382_targetsReachTheHeaderEdgesAndRemainUsableAfterReturningHome() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-agent-family"])
        let home = Sim.element(app, "screen.home")
        let menu = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.exists || menu.exists }
        if !home.exists {
            menu.tap()
            Sim.wait(app, "drawer.dashboard").tap()
        }

        func settledPages() -> XCUIElement {
            let pages = Sim.wait(app, "home.pages")
            Sim.until(10, "The Dashboard has settled") {
                home.frame.minX == app.frame.minX && app.frame.contains(pages.frame)
            }
            XCTAssertTrue(pages.isEnabled && pages.isHittable)
            return pages
        }
        let pages = settledPages()
        let drawer = Sim.wait(app, "home.menu")
        let agents = Sim.wait(app, "home.agents")
        let projects = Sim.wait(app, "home.projects")
        XCTAssertGreaterThan(drawer.frame.height, 0)
        XCTAssertGreaterThanOrEqual(agents.frame.height, drawer.frame.height)
        XCTAssertGreaterThanOrEqual(projects.frame.height, drawer.frame.height)
        XCTAssertFalse(agents.frame.intersects(projects.frame))
        XCTAssertFalse(agents.frame.intersects(pages.frame))

        agents.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15)).tap()
        Sim.wait(app, "agents.summary")
        app.navigationBars.buttons["Done"].firstMatch.tap()
        _ = settledPages()
        projects.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85)).tap()
        Sim.wait(app, "projects.layout")
        app.navigationBars.buttons["Done"].firstMatch.tap()
        settledPages().tap()
        Sim.wait(app, "home.pages.activity").tap()
        Sim.wait(app, "activity.done").tap()
        settledPages().tap()
        Sim.wait(app, "home.pages.needsYou").tap()
        Sim.wait(app, "screen.needsYou")
        Sim.wait(app, "needsYou.ask.fixture.tab-rule")
    }
}
