import XCTest

@MainActor
final class A3700OpeningTests: XCTestCase {
    private func drawer(_ app: XCUIApplication) {
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Home or last chat is ready") { home.exists || chat.exists }
        (home.exists ? home : chat).tap()
    }

    private func opening(_ app: XCUIApplication) -> XCUIElement {
        drawer(app)
        Sim.wait(app, "drawer.settings").tap()
        let menu = Sim.wait(app, "settings.opening")
        if !menu.isHittable { app.swipeUp() }
        return menu
    }

    private func choose(_ mode: String, on app: XCUIApplication, menu: XCUIElement) {
        if menu.value as? String == mode { return }
        menu.tap()
        let item = app.buttons[mode].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 10))
        item.tap()
        Sim.until(10, "The selected opening mode is \(mode)") { menu.value as? String == mode }
    }

    func test_a3700_openHomeAndLastChatAcrossFixtureLaunches() throws {
        let app = Sim.launch(["--fixture"])
        drawer(app)
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        Sim.wait(app, "approval.allow")
        let title = Sim.wait(app, "chat.title").label
        let menu = opening(app)
        let original = try XCTUnwrap(menu.value as? String)
        XCTAssertTrue(["Home", "Last chat"].contains(original))
        defer {
            app.terminate()
            app.launch()
            choose(original, on: app, menu: opening(app))
            app.terminate()
        }
        choose("Home", on: app, menu: menu)
        app.terminate()
        app.launch()
        Sim.wait(app, "home.machines")
        XCTAssertTrue(Sim.element(app, "home.menu").isHittable)
        XCTAssertFalse(Sim.element(app, "chat.menu").exists)
        let persisted = opening(app)
        XCTAssertEqual(persisted.value as? String, "Home")
        Sim.shot("opening-home")
        choose("Last chat", on: app, menu: persisted)
        app.terminate()
        app.launch()
        Sim.wait(app, "chat.menu")
        Sim.wait(app, "approval.allow")
        XCTAssertEqual(Sim.wait(app, "chat.title").label, title)
        XCTAssertFalse(Sim.element(app, "home.menu").exists)
        XCTAssertEqual(opening(app).value as? String, "Last chat")
    }
}
