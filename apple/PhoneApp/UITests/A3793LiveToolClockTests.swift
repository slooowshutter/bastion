import XCTest

@MainActor
final class A3793LiveToolClockTests: XCTestCase {
    func test_a3793_liveCallAdvancesInHistoryAndTheSelectedToolThenLeavesOnSwitch() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-running-review", "--fixture-tool-clock", "--fixture-tool-map"])
        let home = Sim.element(app, "home.menu")
        let menu = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || menu.isHittable }
        (home.isHittable ? home : menu).tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        Sim.wait(app, "approval.allow")
        Sim.wait(app, "chat.title").tap()
        Sim.wait(app, "chat.tab.tab-review").tap()
        Sim.wait(app, "chat.working")
        Sim.wait(app, "chat.title").tap()
        Sim.wait(app, "chats.calls").tap()
        func advances() {
            let row = Sim.wait(app, "calls.row.0")
            Sim.until(10, "Verified running tool clock") { row.label.contains("running · ") && row.label.contains("s elapsed") }
            let before = row.label
            Sim.until(10, "Same running tool advances") { row.label.contains("s elapsed") && row.label != before }
        }
        advances()
        Sim.wait(app, "calls.access").tap()
        Sim.wait(app, "access.summary")
        let read = Sim.wait(app, "access.row.0")
        XCTAssertTrue(read.label.contains("Read"))
        if !read.isHittable { app.swipeUp() }
        read.tap()
        XCTAssertEqual(Sim.wait(app, "access.calls.title").label, "Read")
        advances()
        Sim.wait(app, "calls.row.0").tap()
        XCTAssertTrue(Sim.wait(app, "calls.output").label.contains("Waiting for the result"))
        Sim.shot("current-tool-clock")
        Sim.wait(app, "access.calls.back").tap()
        Sim.wait(app, "access.back").tap()
        Sim.wait(app, "calls.done").tap()
        Sim.wait(app, "chat.tab.tab-rule").tap()
        Sim.wait(app, "approval.allow")
        Sim.wait(app, "chat.title").tap()
        Sim.wait(app, "chats.calls").tap()
        let completed = Sim.wait(app, "calls.row.0")
        XCTAssertTrue(completed.label.contains("3s"), completed.label)
        XCTAssertFalse(completed.label.contains("elapsed"), completed.label)
    }
}
