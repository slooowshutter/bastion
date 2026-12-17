import XCTest

@MainActor
final class A4454MorningReminderSimTests: XCTestCase {
    func test_a4454_fixtureShowsOneDisabledReminderAndLeavesPendingApprovalIntact() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "-phone.opensOnHome", "YES"])
        Sim.wait(app, "home.menu").tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        Sim.wait(app, "approval.dock")
        Sim.wait(app, "chat.menu").tap()
        Sim.wait(app, "drawer.settings").tap()
        let toggle = Sim.wait(app, "settings.morning")
        for _ in 0..<4 where !toggle.isHittable { app.swipeUp() }
        XCTAssertFalse(toggle.isEnabled)
        XCTAssertEqual(toggle.value as? String, "0")
        XCTAssertTrue(Sim.element(app, "settings.notifications").exists)
        XCTAssertTrue(Sim.element(app, "settings.morning.description").label.contains("check Home"))
        XCTAssertTrue(Sim.element(app, "settings.morning.status").label.contains("preview"))
        XCTAssertFalse(Sim.springboard.alerts.firstMatch.exists)
        Sim.wait(app, "settings.done").tap()
        Sim.wait(app, "approval.dock")
    }
}
