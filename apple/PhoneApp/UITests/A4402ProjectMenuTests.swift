import XCTest

@MainActor final class A4402ProjectMenuTests: XCTestCase {
    func test_a4402_eachProjectIsOneChoiceAndAllProjectsRestoresThePendingInbox() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture"])
        let home = Sim.element(app, "home.menu")
        let menu = Sim.element(app, "chat.menu")
        Sim.until(30, "Home or last chat") { home.isHittable || menu.isHittable }
        if !home.isHittable {
            menu.tap()
            Sim.wait(app, "drawer.dashboard").tap()
        }
        Sim.wait(app, "home.needsYou").tap()
        let pending = "needsYou.ask.fixture.tab-rule"
        Sim.wait(app, pending)
        let original = Sim.wait(app, "needsYou.summary").label
        let filter = Sim.wait(app, "needsYou.filter.project")
        let label = "bastion · Home Mac"
        let options = app.buttons.matching(NSPredicate(format: "label == %@", label))
        filter.tap()
        Sim.until(10, "One selectable project with its Mac") {
            options.count == 1 && options.firstMatch.isHittable
        }
        options.firstMatch.tap()
        Sim.until(10, "The selected project is announced") { filter.value as? String == label }
        filter.tap()
        let all = app.buttons["All projects"]
        Sim.until(10, "The project stays selected until reset") {
            options.firstMatch.isSelected && all.isHittable
        }
        all.tap()
        Sim.until(10, "All projects restored") { filter.value as? String == "All projects" }
        XCTAssertEqual(Sim.wait(app, "needsYou.summary").label, original)
        XCTAssertTrue(Sim.element(app, pending).exists)
    }
}
