import XCTest

@MainActor
final class A3530DrawerMatchesTests: XCTestCase {
    func test_a3530_overflowStaysReachableAndResetsWithTyping() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture"])
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.exists || chat.exists }
        (home.exists ? home : chat).tap()
        let field = Sim.wait(app, "drawer.search")
        field.tap()
        app.typeText("bern")
        let more = Sim.wait(app, "drawer.search.all.workspaces")
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'drawer.workspace.fixture.'"))
        Sim.until(10, "Four rows across the workspace headings") { rows.count == 4 }
        if !more.isHittable { Sim.wait(app, "drawer").swipeUp() }
        more.tap()
        Sim.until(10, "Show all expands the workspace results") { !more.exists && rows.count > 4 }
        field.tap()
        app.typeText("/")
        Sim.until(10, "A query edit collapses the same matches") { more.exists && rows.count == 4 }
        Sim.wait(app, "drawer.clear").tap()
        field.tap()
        app.typeText("badge cop")
        let badge = Sim.wait(app, "drawer.result.fixture.ws-tie.tab-badge")
        Sim.until(10, "The new first result is visible above the keyboard") { badge.isHittable }
        XCTAssertTrue(badge.label.contains("Tie badge copy"))
        Sim.shot("matches-chat")
        app.typeText("\n")
        Sim.until(15, "Return opens the marked chat") { Sim.element(app, "chat.title").label.contains("Tie badge copy") }
    }
}
