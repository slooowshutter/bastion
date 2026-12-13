import XCTest

@MainActor
final class A3567ShipChangesTests: XCTestCase {
    func test_a3567_shipOpensWorkspaceFilesAndOnlyTheRequestedDiffThenReturnsToShip() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture"])
        let home = Sim.element(app, "home.menu")
        let menu = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || menu.isHittable }
        if !home.isHittable {
            menu.tap()
            Sim.wait(app, "drawer.dashboard").tap()
        }
        Sim.wait(app, "home.row.fixture/ws-admin").tap()
        Sim.wait(app, "chat.ship.open").tap()
        let changes = Sim.wait(app, "ship.changes")
        XCTAssertEqual(changes.label, "Changes, 412 added, 18 removed")
        XCTAssertFalse(Sim.element(app, "sheet.changes").exists)
        changes.tap()
        XCTAssertEqual(Sim.wait(app, "changes.title").label, "Workspace changes")
        let first = Sim.wait(app, "changes.file.0")
        let second = Sim.wait(app, "changes.file.1")
        XCTAssertTrue(first.label.contains("admin/charts/overview.csv"), first.label)
        XCTAssertTrue(second.label.contains("admin/charts/traffic.csv") && second.label.contains("Added"), second.label)
        XCTAssertFalse(Sim.element(app, "changes.diff").exists)
        Sim.shot("ship-workspace-files")
        second.tap()
        Sim.wait(app, "changes.diff")
        XCTAssertEqual(first.value as? String, "Collapsed")
        XCTAssertEqual(second.value as? String, "Expanded")
        Sim.wait(app, "changes.done").tap()
        Sim.until(15, "Same Ship sheet") {
            changes.isHittable && Sim.element(app, "ship.title").label.contains("#212")
        }
        Sim.wait(app, "ship.close").tap()
        Sim.until(15, "Same workspace") { Sim.element(app, "chat.ship.open").isHittable }
    }
}
