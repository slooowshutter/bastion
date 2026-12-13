import XCTest

@MainActor
final class A3197ChangesCardUITests: XCTestCase {
    func test_a3197_workspaceCardOpensFileListBeforeReadingADiff() {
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
        let card = Sim.wait(app, "chat.changes")
        for label in ["2 files changed", "412 added, 18 removed", "admin/charts/overview.csv", "admin/charts/traffic.csv"] {
            XCTAssertTrue(card.label.contains(label), card.label)
        }
        Sim.shot("workspace-changes-card")
        card.tap()
        Sim.wait(app, "sheet.changes")
        Sim.wait(app, "changes.file.0")
        XCTAssertFalse(Sim.element(app, "changes.diff").exists)
        Sim.wait(app, "changes.file.1").tap()
        Sim.wait(app, "changes.diff")
        Sim.wait(app, "changes.done").tap()
        Sim.until(10, "Back in the same workspace") { card.isHittable && Sim.element(app, "chat.ship.open").exists }
    }
}
