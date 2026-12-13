import XCTest

@MainActor
final class A3211NeedsYouProjectTests: XCTestCase {
    func test_a3211_filterThenOpenTheWorkspaceWithoutAnswering() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture"])
        let home = Sim.element(app, "home.menu")
        let menu = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || menu.isHittable }
        if !home.isHittable {
            menu.tap()
            Sim.wait(app, "drawer.dashboard").tap()
        }
        Sim.wait(app, "home.needsYou").tap()
        let id = "needsYou.test.fixture.ws-admin.charts"
        Sim.wait(app, id)
        let summary = Sim.wait(app, "needsYou.summary").label
        let projects = Sim.wait(app, "needsYou.filter.project")
        projects.tap()
        let option = app.buttons.matching(NSPredicate(format: "label == %@", "bastion · Home Mac")).firstMatch
        XCTAssertTrue(option.waitForExistence(timeout: 10))
        option.tap()
        Sim.wait(app, "needsYou.filter.reset")
        Sim.wait(app, "needsYou.filter.test").tap()
        XCTAssertTrue(Sim.element(app, "needsYou.ask.fixture.tab-rule").waitForNonExistence(timeout: 10))
        XCTAssertEqual(Sim.wait(app, "needsYou.summary").label, summary)
        Sim.shot("needs-project-filter")
        Sim.wait(app, "needsYou.filter.reset").tap()
        Sim.wait(app, "needsYou.ask.fixture.tab-rule")
        Sim.wait(app, "needsYou.filter.test").tap()
        let link = app.buttons[id + ".workspace"]
        XCTAssertTrue(link.waitForExistence(timeout: 10))
        for _ in 0..<4 where !link.isHittable { app.swipeUp() }
        XCTAssertTrue(link.isHittable)
        XCTAssertTrue(link.label.contains("Admin charts"))
        XCTAssertTrue(link.label.contains("bastion"))
        XCTAssertTrue(link.label.contains("Home Mac"))
        XCTAssertTrue(Sim.wait(app, id + ".later").isEnabled)
        link.tap()
        XCTAssertTrue(Sim.wait(app, "chat.changes").label.contains("admin/charts/overview.csv"))
    }
}
