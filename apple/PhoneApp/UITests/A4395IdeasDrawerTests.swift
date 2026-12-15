import XCTest

@MainActor
final class A4395IdeasDrawerTests: XCTestCase {
    private func open(_ place: String) -> XCUIApplication {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture"])
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || chat.isHittable }
        (home.isHittable ? home : chat).tap()
        Sim.wait(app, place).tap()
        selected(app, place == "drawer.bookmarks" ? "ideas.filter.x" : "ideas.filter.all")
        return app
    }

    private func selected(_ app: XCUIApplication, _ id: String) {
        let item = Sim.wait(app, id)
        Sim.until(10, "\(id) selected on screen") { item.isHittable && item.isSelected }
    }

    private func drawer(_ app: XCUIApplication, bookmarks: Bool) {
        Sim.wait(app, "ideas.menu").tap()
        let x = Sim.wait(app, "drawer.bookmarks")
        let ideas = Sim.wait(app, "drawer.ideas")
        Sim.until(10, "Only the visible destination is selected. Bookmarks expected \(bookmarks)") {
            x.isHittable && ideas.isHittable && x.isSelected == bookmarks && ideas.isSelected != bookmarks
        }
    }

    func test_a4395_localXCanReturnToAllFromIdeas() {
        let app = open("drawer.ideas")
        Sim.wait(app, "ideas.filter.x").tap()
        selected(app, "ideas.filter.x")
        drawer(app, bookmarks: true)
        Sim.wait(app, "drawer.ideas").tap()
        selected(app, "ideas.filter.all")
    }

    func test_a4395_bookmarksAfterLocalChangesAndAsks() {
        let app = open("drawer.bookmarks")
        for id in ["ideas.filter.ideas", "ideas.filter.all", "ideas.page.asks"] {
            Sim.wait(app, id).tap()
            selected(app, id)
            drawer(app, bookmarks: false)
            Sim.wait(app, "drawer.bookmarks").tap()
            selected(app, "ideas.filter.x")
        }
    }
}
