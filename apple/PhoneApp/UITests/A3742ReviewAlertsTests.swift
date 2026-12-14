import XCTest

@MainActor
final class A3742ReviewAlertsTests: XCTestCase {
    func test_a3742_onlyTheRequestedReviewAlertsTurnOnAndBothCanBeTurnedOff() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-phone-alerts"])
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || chat.isHittable }
        (home.isHittable ? home : chat).tap()
        Sim.wait(app, "drawer.settings").tap()
        func openAlerts() {
            Sim.wait(app, "settings.accounts.session")
            let alerts = Sim.wait(app, "settings.alerts")
            for _ in 0..<4 where !alerts.isHittable { app.swipeUp() }
            Sim.until(10, "Back in Settings") { alerts.isHittable }
            alerts.tap()
        }
        openAlerts()
        let machine = Sim.wait(app, "alerts.machine").label
        XCTAssertTrue(machine.contains("Home Mac") && machine.contains("this iPhone"), machine)
        let ready = Sim.wait(app, "alerts.reviews.readyToMerge")
        let merged = Sim.wait(app, "alerts.reviews.merged")
        XCTAssertEqual(ready.label, "Ready to merge")
        XCTAssertEqual(merged.label, "Merged")
        func check(_ first: String, _ second: String) {
            Sim.until(15, "Read back both review alerts without changing agent alerts") {
                ready.isEnabled && merged.isEnabled && ready.value as? String == first && merged.value as? String == second
                    && Sim.element(app, "alerts.reviews.refresh").exists
                    && Sim.element(app, "alerts.needsYou").value as? String == "1"
                    && Sim.element(app, "alerts.failed").value as? String == "1"
                    && Sim.element(app, "alerts.finished").value as? String == "1"
            }
        }
        func toggle(_ control: XCUIElement) {
            if !control.isHittable { app.swipeUp() }
            control.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        }
        check("0", "0")
        toggle(ready)
        check("1", "0")
        Sim.shot("paired-review-alerts")
        toggle(merged)
        check("1", "1")
        Sim.wait(app, "alerts.done").tap()
        openAlerts()
        check("1", "1")
        toggle(ready)
        check("0", "1")
        toggle(merged)
        check("0", "0")
        Sim.wait(app, "alerts.done").tap()
        Sim.wait(app, "settings.done").tap()
    }
}
