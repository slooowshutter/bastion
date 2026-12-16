import XCTest

@MainActor
final class A4477RailMergesTests: XCTestCase {
    func test_a4477_checkCurrentRepositoryAndDiscardReadingOnBack() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-project-merges", "-phone.opensOnHome", "YES"])
        Sim.wait(app, "home.menu").tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        Sim.wait(app, "chat.menu").tap()
        Sim.wait(app, "drawer.rail").tap()
        Sim.wait(app, "rail.home").tap()
        Sim.wait(app, "rail.home.panel")
        let menu = Sim.wait(app, "rail.home.merges.menu")
        let result = Sim.element(app, "rail.home.merges.result")
        let repo = "bastion-sample/bastion on Home Mac"
        XCTAssertFalse(result.exists)
        menu.tap()
        XCTAssertTrue(app.buttons[repo].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["studio/bastion on Home Mac"].exists)
        XCTAssertFalse(result.exists)
        app.buttons[repo].tap()
        Sim.until(10, "one explicit read through the observation time") {
            result.exists && result.label.hasPrefix("1 pull request · GitHub through ")
        }
        XCTAssertEqual(Sim.wait(app, "rail.home.merges.source").label, repo)
        Sim.shot("rail-merged-today")
        Sim.wait(app, "rail.back").tap()
        Sim.until(10, "the previous Home panel is gone") {
            !Sim.element(app, "rail.home.panel").exists && Sim.element(app, "rail.home").isHittable
        }
        Sim.wait(app, "rail.home").tap()
        Sim.wait(app, "rail.home.merges.menu")
        XCTAssertFalse(result.exists)
        XCTAssertFalse(Sim.element(app, "rail.home.merges.recheck").exists)
    }
}
