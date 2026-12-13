import XCTest

@MainActor
final class A3235ShipChecksTests: XCTestCase {
    func test_a3235_checksOpenAndCloseWithoutLeavingTheChat() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture"])
        let home = Sim.element(app, "home.menu")
        let menu = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || menu.isHittable }
        (home.isHittable ? home : menu).tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-admin").tap()
        let button = Sim.wait(app, "chat.ship.toggle")
        XCTAssertFalse(Sim.element(app, "chat.ship.checks").exists)
        button.tap()
        let branches = Sim.wait(app, "chat.ship.branches")
        XCTAssertTrue(branches.label.contains("admin-charts"))
        XCTAssertTrue(Sim.wait(app, "chat.ship.check").label.contains("Passed"))
        XCTAssertTrue(menu.isHittable)
        Sim.shot("inline-checks")
        button.tap()
        Sim.until(5, "Checks collapsed") { !branches.exists }
        Sim.wait(app, "chat.ship.open").tap()
        Sim.until(15, "Ship opens the same review") { Sim.element(app, "ship.title").label.contains("#212") }
        Sim.wait(app, "ship.close").tap()
        Sim.wait(app, "chat.ship.toggle")
    }
}
