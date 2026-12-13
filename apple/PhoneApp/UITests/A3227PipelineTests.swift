import XCTest

@MainActor
final class A3227PipelineTests: XCTestCase {
    func test_a3227_overviewLeadsToShipWithoutChangingTheReview() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture"])
        let home = Sim.element(app, "home.menu")
        let menu = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || menu.isHittable }
        if !home.isHittable {
            menu.tap()
            Sim.wait(app, "drawer.dashboard").tap()
        }
        let card = Sim.wait(app, "home.pipeline")
        let merge = Sim.wait(app, "home.ship.fixture/ws-glossary")
        for _ in 0..<4 where !merge.isHittable { app.swipeUp() }
        XCTAssertTrue(card.exists && merge.isHittable)
        Sim.shot("dashboard-pipeline")
        merge.tap()
        Sim.until(15, "Ship opens the right review") { Sim.element(app, "ship.title").label.contains("#205") }
        Sim.wait(app, "ship.close").tap()
        Sim.wait(app, "home.ship.fixture/ws-glossary")
    }
}
