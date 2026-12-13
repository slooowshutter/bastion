import XCTest

@MainActor
final class A3107NavigationTests: XCTestCase {
    private func dashboard() -> XCUIApplication {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--setup-failed"])
        Sim.until(30, "waiting for the Dashboard or last chat") {
            Sim.element(app, "screen.home").exists || Sim.element(app, "chat.menu").exists
        }
        if !Sim.element(app, "screen.home").exists {
            Sim.wait(app, "chat.menu").tap()
            Sim.wait(app, "drawer.dashboard").tap()
        }
        Sim.wait(app, "screen.home", 10)
        return app
    }

    func test_a3107_homeOpensTheQueue() {
        let app = dashboard()
        let needs = Sim.wait(app, "home.needsYou", 15)
        Sim.shot("home")
        needs.tap()
        Sim.wait(app, "screen.needsYou", 10)
        Sim.shot("needs")
    }

    func test_a3107_findInBookmarks() {
        let app = dashboard()
        Sim.wait(app, "home.menu").tap()
        Sim.wait(app, "drawer.bookmarks").tap()
        Sim.wait(app, "screen.ideas", 10)
        let search = Sim.wait(app, "ideas.searchBookmarks", 15)
        Sim.wait(app, "ideas.folders", 15)
        Sim.shot("bookmarks")
        search.tap()
        search.typeText("nothingmatchesxyz")
        Sim.wait(app, "ideas.searchNote", 10)
        Sim.shot("search")
    }

    func test_a3107_paperclipOffersFilesAndPhotos() {
        let app = dashboard()
        Sim.wait(app, "home.menu").tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        Sim.wait(app, "screen.chat", 10)
        let attach = Sim.wait(app, "composer.attach", 15)
        Sim.until(10, "the current workspace can accept attachments") { attach.isEnabled && attach.isHittable }
        attach.tap()
        XCTAssertTrue(app.buttons["Files"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Photos"].exists)
        Sim.shot("paperclip")
    }
}
