import XCTest

@MainActor final class A4313HomePagesTests: XCTestCase {
    func test_a4313_menuVisitsExistingSheetsThenSwitchesToNeedsYou() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-agent-family"])
        let pages = Sim.element(app, "home.pages")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { pages.isHittable || chat.isHittable }
        if !pages.isHittable {
            chat.tap()
            Sim.wait(app, "drawer.dashboard").tap()
        }
        func choose(_ id: String) {
            Sim.wait(app, "home.pages")
            let home = Sim.element(app, "screen.home")
            Sim.until(10, "The Dashboard has settled") {
                home.frame.minX == app.frame.minX && app.frame.contains(pages.frame)
            }
            Sim.until(10, "Pages on Dashboard") { pages.isHittable && pages.isEnabled }
            pages.tap()
            Sim.wait(app, "home.pages." + id).tap()
        }
        choose("agents")
        Sim.wait(app, "agents.summary")
        app.navigationBars.buttons["Done"].firstMatch.tap()
        choose("projects")
        Sim.wait(app, "projects.layout")
        app.navigationBars.buttons["Done"].firstMatch.tap()
        for (page, done) in [("activity", "activity.done"), ("memory", "memory.done"),
                             ("habits", "habits.done"), ("artifacts", "home.artifacts.done"),
                             ("machines", "machines.done")] {
            choose(page)
            Sim.wait(app, done).tap()
        }
        choose("needsYou")
        Sim.wait(app, "screen.needsYou")
        Sim.wait(app, "needsYou.ask.fixture.tab-rule")
        XCTAssertFalse(pages.isHittable)
    }
}
