import XCTest

@MainActor
final class A3505TrackTests: XCTestCase {
    func test_a3505_headerShowsTheSameBranchAsShipAndLeavesTheBarWorking() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture"])
        let home = Sim.element(app, "home.menu")
        let menu = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || menu.isHittable }
        (home.isHittable ? home : menu).tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-admin").tap()
        let track = Sim.wait(app, "chat.ship.track")
        XCTAssertTrue(track.label.contains("Review"))
        XCTAssertTrue(Sim.wait(app, "chat.ship.open").label.contains("In review"))
        Sim.shot("compact-track")
        track.tap()
        Sim.until(15, "Ship opens the selected branch") { Sim.element(app, "ship.title").label.contains("#212") }
        Sim.wait(app, "ship.close").tap()
        Sim.wait(app, "chat.ship.toggle").tap()
        Sim.wait(app, "chat.ship.branches")
    }
}
