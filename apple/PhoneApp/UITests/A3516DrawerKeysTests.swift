import XCTest

@MainActor
final class A3516DrawerKeysTests: XCTestCase {
    private func openDrawer() -> (XCUIApplication, XCUIElement) {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture"])
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || chat.isHittable }
        let menu = home.isHittable ? home : chat
        menu.tap()
        Sim.wait(app, "drawer.search")
        return (app, menu)
    }

    func test_a3516_searchKeyOpensTheMarkedChat() {
        let (app, _) = openDrawer()
        Sim.wait(app, "drawer.search.focus").tap()
        Sim.until(10, "Slash focuses the search field") { app.keyboards.firstMatch.exists }
        app.typeText("badge cop")
        let badge = Sim.wait(app, "drawer.result.fixture.ws-tie.tab-badge")
        XCTAssertTrue(badge.isHittable)
        Sim.shot("drawer-key-chat")
        app.typeText("\n")
        Sim.wait(app, "chat.title").tap()
        let selected = Sim.wait(app, "chat.tab.tab-badge")
        Sim.until(10, "The exact chat is selected") { selected.isSelected }
    }

    func test_a3516_searchKeyReviewsButNeverArchivesAndReopeningClearsSearch() {
        let (app, menu) = openDrawer()
        let field = Sim.wait(app, "drawer.search")
        field.tap()
        app.typeText("view pr 212")
        Sim.wait(app, "drawer.action.view.fixture.ws-admin")
        app.typeText("\n")
        Sim.until(15, "Ship opens for the exact review") { Sim.element(app, "ship.title").label.contains("#212") }
        Sim.wait(app, "ship.close").tap()
        Sim.until(10, "Original screen available") { menu.isHittable }
        menu.tap()
        Sim.wait(app, "drawer.search.focus")
        XCTAssertFalse(Sim.element(app, "drawer.clear").exists)
        field.tap()
        app.typeText("archive challenge")
        let archive = Sim.wait(app, "drawer.action.archive.fixture.ws-cap")
        app.typeText("\n")
        Sim.until(10, "Search dismisses the keyboard") { !app.keyboards.firstMatch.exists }
        XCTAssertTrue(archive.isHittable)
        XCTAssertFalse(Sim.element(app, "sheet.archive").exists)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: 0.35)).tap()
        Sim.until(10, "Drawer closed") { menu.isHittable }
        menu.tap()
        Sim.wait(app, "drawer.search.focus")
        XCTAssertFalse(Sim.element(app, "drawer.clear").exists)
    }
}
