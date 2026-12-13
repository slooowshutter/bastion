import XCTest

@MainActor
final class A3151ShipBarUITests: XCTestCase {
    override func setUp() async throws {
        continueAfterFailure = false
    }

    func test_a3151_reviewBarOpensShipAndMergedSheetOnlyOpensAPreview() {
        let app = Sim.launch(["--fixture"])
        let dashboard = Sim.element(app, "screen.home")
        let menu = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { dashboard.exists || menu.exists }
        if !dashboard.exists {
            menu.tap()
            Sim.wait(app, "drawer.dashboard").tap()
        }
        Sim.wait(app, "home.row.fixture/ws-admin").tap()
        let bar = Sim.wait(app, "chat.ship.open")
        XCTAssertTrue(bar.label.contains("In review"))
        XCTAssertFalse(Sim.element(app, "chat.ship.archive").exists)
        Sim.shot("ship-bar")
        bar.tap()
        Sim.until(15, "Ship opens the selected workspace") { Sim.element(app, "ship.title").label.contains("#212") }
        Sim.wait(app, "ship.close").tap()

        Sim.wait(app, "chat.menu").tap()
        let search = Sim.wait(app, "drawer.search")
        search.tap()
        search.typeText("people challenge")
        Sim.wait(app, "drawer.workspace.fixture.ws-cap").tap()
        // This fixture's merged chat has no messages. Ship is still available in Chats.
        Sim.wait(app, "chat.title").tap()
        Sim.wait(app, "chats.ship").tap()
        Sim.wait(app, "ship.merged")
        Sim.wait(app, "ship.archive").tap()
        Sim.wait(app, "sheet.archive")
        XCTAssertFalse(Sim.element(app, "archive.undo").exists)
        Sim.wait(app, "archive.close").tap()
        Sim.until(10, "Cancel keeps the chat open") { Sim.element(app, "chat.title").isHittable }
        XCTAssertFalse(Sim.element(app, "chat.ship.open").exists)
    }
}
