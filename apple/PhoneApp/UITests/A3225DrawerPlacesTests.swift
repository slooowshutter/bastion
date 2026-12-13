import XCTest

@MainActor
final class A3225DrawerPlacesTests: XCTestCase {
    func test_a3225_openPlacesAndDismissSearch() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture"])
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || chat.isHittable }

        func open(_ menu: String, _ query: String, _ id: String, _ destination: String) {
            Sim.wait(app, menu).tap()
            let field = Sim.wait(app, "drawer.search")
            XCTAssertFalse(Sim.element(app, "drawer.clear").exists)
            XCTAssertFalse(Sim.element(app, "drawer.place.\(id)").exists)
            field.tap()
            field.typeText(query)
            let place = Sim.wait(app, "drawer.place.\(id)")
            Sim.until(10, "place is available above the keyboard") {
                app.keyboards.firstMatch.exists && place.isHittable && place.isEnabled
            }
            if id == "machines" {
                XCTAssertTrue(place.label.contains("Home Mac"), place.label)
                Sim.shot("drawer-place-machines")
            }
            place.tap()
            Sim.wait(app, destination)
            Sim.until(10, "search closes and the keyboard dismisses") {
                !field.isHittable && !app.keyboards.firstMatch.exists
            }
        }

        open(home.isHittable ? "home.menu" : "chat.menu", "dashboard", "dashboard", "screen.home")
        open("home.menu", "needs you", "needsYou", "screen.needsYou")
        open("needsYou.menu", "ideas asks", "ideas", "screen.ideas")
        open("ideas.menu", "notifications", "settings", "sheet.settings")
        Sim.wait(app, "settings.done").tap()
        open("ideas.menu", "home mac", "machines", "sheet.machines")
        Sim.wait(app, "machines.row.fixture")
        Sim.wait(app, "machines.done").tap()
        Sim.wait(app, "screen.ideas")
    }
}
