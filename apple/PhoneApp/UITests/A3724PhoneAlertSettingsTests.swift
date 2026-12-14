import XCTest

@MainActor
final class A3724PhoneAlertSettingsTests: XCTestCase {
    func test_a3724_filterOnlyTheSelectedAlertAndKeepTheDraftAndApproval() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-phone-alerts"])
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || chat.isHittable }
        (home.isHittable ? home : chat).tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        Sim.wait(app, "approval.allow")
        let composer = Sim.wait(app, "composer.text")
        let draft = "Keep the pending decision"
        composer.tap()
        app.typeText(draft)
        chat.tap()
        Sim.wait(app, "drawer.settings").tap()
        func openAlerts() {
            Sim.wait(app, "settings.accounts.session")
            let alerts = Sim.wait(app, "settings.alerts")
            for _ in 0..<4 where !alerts.isHittable { app.swipeUp() }
            Sim.until(10, "Back in Settings") { alerts.isHittable }
            XCTAssertTrue(Sim.element(app, "settings.notifications").exists)
            alerts.tap()
        }
        openAlerts()
        let machine = Sim.wait(app, "alerts.machine").label
        XCTAssertTrue(machine.contains("Home Mac") && machine.contains("this iPhone"), machine)
        let needs = Sim.wait(app, "alerts.needsYou")
        let failed = Sim.wait(app, "alerts.failed")
        let finished = Sim.wait(app, "alerts.finished")
        XCTAssertEqual(failed.label, "Stopped")
        func check(_ stopped: String, _ done: String) {
            Sim.until(15, "Read back changes for this iPhone") {
                needs.isEnabled && failed.isEnabled && finished.isEnabled && needs.value as? String == "1"
                    && failed.value as? String == stopped && finished.value as? String == done
                    && Sim.element(app, "alerts.refresh").exists
            }
        }
        let offset = CGVector(dx: 0.92, dy: 0.5)
        check("1", "1")
        failed.coordinate(withNormalizedOffset: offset).tap()
        check("0", "1")
        finished.coordinate(withNormalizedOffset: offset).tap()
        check("0", "0")
        failed.coordinate(withNormalizedOffset: offset).tap()
        check("1", "0")
        Sim.wait(app, "alerts.done").tap()
        openAlerts()
        Sim.wait(app, "alerts.refresh")
        check("1", "0")
        Sim.shot("paired-agent-alerts")
        Sim.wait(app, "alerts.done").tap()
        Sim.wait(app, "settings.done").tap()
        Sim.until(15, "The same draft and unanswered approval remain") {
            composer.value as? String == draft && Sim.element(app, "approval.allow").isHittable
        }
    }
}
