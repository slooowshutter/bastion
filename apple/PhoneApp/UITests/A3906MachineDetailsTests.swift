import XCTest

@MainActor
final class A3906MachineDetailsTests: XCTestCase {
    func test_a3906_selectSwitchAndCollapseMacsWithIndependentHealthControls() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-machine-facts", "--fixture-tool-comparison"])
        let home = Sim.element(app, "home.menu")
        let menu = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || menu.isHittable }
        (home.isHittable ? home : menu).tap()
        Sim.wait(app, "drawer.machines").tap()
        let first = Sim.wait(app, "machines.row.fixture")
        let second = Sim.wait(app, "machines.row.fixture-away")
        let homeTitle = Sim.element(app, "machines.details.fixture.title")
        let workTitle = Sim.element(app, "machines.details.fixture-away.title")
        Sim.until(15, "Two live Macs ready for inspection") {
            first.value as? String == "Collapsed" && second.value as? String == "Collapsed"
        }
        XCTAssertFalse(homeTitle.exists || workTitle.exists)
        first.tap()
        let activity = Sim.wait(app, "machines.details.fixture.chat.tab-rule")
        XCTAssertTrue(activity.label.contains("Standings tie-break") && activity.label.contains("Needs you"), activity.label)
        XCTAssertTrue(Sim.wait(app, "machines.details.fixture.storage").label.contains("782 GB of 994 GB used"))
        XCTAssertTrue(first.isSelected && !second.isSelected && homeTitle.label.contains("Home Mac"))
        XCTAssertFalse(Sim.element(app, "machines.facts.hardware").exists)
        XCTAssertFalse(Sim.element(app, "machine.load.chart").exists)
        Sim.shot("machines-home-detail")

        let facts = Sim.wait(app, "machines.health.fixture.facts")
        for _ in 0..<4 where !facts.isHittable { app.swipeUp(velocity: .slow) }
        facts.tap()
        XCTAssertEqual(Sim.wait(app, "machines.facts.name").label, "Home Mac")
        XCTAssertTrue(Sim.wait(app, "machines.facts.power").label.contains("On battery"))
        Sim.wait(app, "machines.facts.done").tap()
        Sim.wait(app, "machines.health.fixture.keepAwake")
        Sim.wait(app, "machines.health.fixture.restart")
        Sim.wait(app, "machines.health.fixture.load")
        Sim.wait(app, "machines.terminal.fixture")
        Sim.until(15, "The same selection after checking hardware") { first.isSelected && homeTitle.exists }
        for _ in 0..<6 where !second.isHittable { app.swipeUp(velocity: .slow) }
        second.tap()
        Sim.until(15, "Only Work Mac is selected") {
            !homeTitle.exists && !first.isSelected && second.isSelected && workTitle.exists
        }
        XCTAssertTrue(workTitle.label.contains("Work Mac"))
        Sim.wait(app, "machines.details.fixture-away.chat.tab-rule")
        XCTAssertFalse(Sim.element(app, "machines.terminal.status").exists)
        Sim.shot("machines-work-detail")
        for _ in 0..<4 where !second.isHittable { app.swipeDown(velocity: .slow) }
        second.tap()
        Sim.until(10, "Second tap collapses the selected Mac") {
            !workTitle.exists && !homeTitle.exists && second.value as? String == "Collapsed"
        }
        Sim.wait(app, "machines.thisPhone")
        Sim.wait(app, "machines.done").tap()
    }
}
