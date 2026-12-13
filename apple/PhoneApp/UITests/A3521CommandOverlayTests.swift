import XCTest

@MainActor
final class A3521CommandOverlayTests: XCTestCase {
    private func ready(_ app: XCUIApplication) -> XCUIElement {
        continueAfterFailure = false
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || chat.isHittable }
        return home.isHittable ? home : chat
    }

    private func open(_ id: String, on app: XCUIApplication) {
        Sim.wait(app, id).tap()
        Sim.wait(app, "commands.cancel")
        let search = Sim.wait(app, "commands.search")
        Sim.until(10, "Command field is hittable") { search.isHittable }
        Sim.until(10, "Commands has a visible keyboard") { app.keyboards.firstMatch.exists }
    }

    func test_a3521_dashboardCardAndBothHeadersKeepTheirPlaces() {
        let app = Sim.launch(["--fixture"])
        let menu = ready(app)
        if menu.identifier != "home.menu" {
            menu.tap()
            Sim.wait(app, "drawer.dashboard").tap()
        }
        open("home.commandCard", on: app)
        Sim.wait(app, "drawer.action.merge.fixture.ws-glossary")
        Sim.shot("commands-home")
        Sim.wait(app, "commands.cancel").tap()
        Sim.until(10, "Cancel returns to Dashboard") {
            Sim.element(app, "home.menu").isHittable && !app.keyboards.firstMatch.exists
        }
        open("home.commands", on: app)
        app.typeText("ideas")
        Sim.wait(app, "drawer.place.ideas").tap()
        Sim.wait(app, "screen.ideas")
        open("ideas.commands", on: app)
        app.typeText("view pr 212")
        Sim.wait(app, "drawer.action.view.fixture.ws-admin")
        Sim.wait(app, "commands.cancel").tap()
        Sim.until(10, "Cancel returns to Ideas without opening Ship") {
            !Sim.element(app, "ship.title").exists && Sim.element(app, "ideas.menu").isHittable
        }
        Sim.wait(app, "ideas.menu").tap()
        Sim.wait(app, "drawer.search.focus")
        XCTAssertFalse(Sim.element(app, "commands.cancel").exists)
    }

    func test_a3521_chatDraftSurvivesCancelAndRecentOpensExactSibling() {
        let app = Sim.launch(["--fixture", "--setup-failed"])
        ready(app).tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        let field = Sim.wait(app, "composer.text", 15)
        Sim.until(10, "Ready to type") { field.isEnabled && field.isHittable }
        let message = "Keep this draft"
        field.tap()
        app.typeText(message)
        open("chat.commands", on: app)
        app.typeText("merge glos")
        Sim.wait(app, "drawer.action.merge.fixture.ws-glossary")
        Sim.wait(app, "commands.cancel").tap()
        Sim.until(10, "The original draft is unchanged") { field.isHittable && field.value as? String == message }
        open("chat.commands", on: app)
        let badge = Sim.wait(app, "commands.recent.fixture.ws-tie.tab-badge")
        XCTAssertFalse(Sim.element(app, "commands.recent.fixture.ws-tie.tab-rule").exists)
        if !badge.isHittable { Sim.wait(app, "commands").swipeUp() }
        badge.tap()
        Sim.wait(app, "chat.title").tap()
        let selected = Sim.wait(app, "chat.tab.tab-badge")
        Sim.until(10, "The chosen chat is open") { selected.isSelected }
    }
}
