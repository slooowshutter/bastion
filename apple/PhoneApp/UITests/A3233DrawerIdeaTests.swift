import XCTest

@MainActor
final class A3233DrawerIdeaTests: XCTestCase {
    func test_a3233_saveSearchToIdeasAndOpenTheSavedItem() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture"])
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || chat.isHittable }
        let menu = home.isHittable ? home : chat
        menu.tap()
        let field = Sim.wait(app, "drawer.search")
        field.tap()
        field.typeText("Ski")
        XCTAssertFalse(Sim.element(app, "drawer.saveIdea").exists)
        field.typeText(" photo albums")
        let title = "Ski photo albums"
        let save = Sim.wait(app, "drawer.saveIdea")
        XCTAssertTrue(save.label.contains(title), save.label)
        Sim.until(10, "save is above the keyboard") {
            app.keyboards.firstMatch.exists && save.isEnabled && save.isHittable
        }
        Sim.shot("drawer-save-idea")
        save.tap()
        let toast = Sim.wait(app, "drawer.savedIdea", 10)
        XCTAssertTrue(toast.label.contains(title), toast.label)
        XCTAssertTrue(toast.waitForNonExistence(timeout: 10))
        Sim.until(10, "the drawer and keyboard closed") { !app.keyboards.firstMatch.exists && menu.isHittable }
        menu.tap()
        Sim.wait(app, "drawer.search").tap()
        field.typeText(title)
        let found = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'drawer.idea.' AND label CONTAINS %@", title))
        XCTAssertTrue(found.firstMatch.waitForExistence(timeout: 10))
        XCTAssertEqual(found.count, 1)
        found.firstMatch.tap()
        Sim.wait(app, "screen.idea")
    }
}
