import XCTest

@MainActor
final class A4209CommandPlacesTests: XCTestCase {
    func test_a4209_commandsOpenBookmarksWithReturnAndChiefByTap() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--chief"])
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || chat.isHittable }
        if !home.isHittable {
            chat.tap()
            Sim.wait(app, "drawer.dashboard").tap()
        }
        func search(_ button: String, _ text: String) {
            Sim.wait(app, button).tap()
            let field = Sim.wait(app, "commands.search")
            Sim.until(10, "Search is focused") { field.isHittable && app.keyboards.firstMatch.exists }
            app.typeText(text)
        }
        search("home.commands", "saved posts")
        Sim.wait(app, "drawer.place.bookmarks")
        app.typeText("\n")
        Sim.until(10, "X Bookmarks is selected and search closed") {
            Sim.element(app, "ideas.filter.x").isSelected && !Sim.element(app, "commands.search").exists
                && !app.keyboards.firstMatch.exists
        }
        search("ideas.commands", "threads")
        Sim.wait(app, "drawer.place.chief").tap()
        Sim.wait(app, "chief.thread.fixture.chat-chief-walk")
        Sim.until(10, "Chief is visible and search closed") {
            Sim.element(app, "chief.menu").isHittable && !Sim.element(app, "commands.search").exists
                && !app.keyboards.firstMatch.exists
        }
    }

    func test_a4209_projectSearchDoesNotOfferGlobalPlaces() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--chief"])
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || chat.isHittable }
        (home.isHittable ? home : chat).tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        let composer = Sim.wait(app, "composer.text")
        Sim.until(15, "Live chat") { composer.isEnabled && composer.isHittable }
        Sim.wait(app, "chat.menu").tap()
        Sim.wait(app, "drawer.rail").tap()
        Sim.wait(app, "rail.project.fixture.proj-fixture").tap()
        Sim.wait(app, "rail.title")
        let field = Sim.wait(app, "drawer.search")
        for id in ["chief", "bookmarks"] {
            field.tap()
            app.typeText(id)
            Sim.until(10, "Project search accepted text") { field.value as? String == id }
            XCTAssertFalse(Sim.element(app, "drawer.place.\(id)").exists)
            Sim.wait(app, "drawer.clear").tap()
        }
    }
}
