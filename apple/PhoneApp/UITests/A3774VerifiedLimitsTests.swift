import XCTest

@MainActor
final class A3774VerifiedLimitsTests: XCTestCase {
    func test_a3774_confirmedDrawerWindowAgreesWithSettingsAndKeepsTheChat() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture"])
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || chat.isHittable }
        (home.isHittable ? home : chat).tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        Sim.wait(app, "approval.allow")
        let title = Sim.wait(app, "chat.title").label
        chat.tap()
        let settings = Sim.wait(app, "drawer.settings")
        Sim.until(15, "Verified session in the drawer") {
            settings.label.contains("Claude account b") && settings.label.contains("21 percent")
        }
        settings.tap()
        let profile = Sim.wait(app, "settings.profile")
        XCTAssertTrue(profile.label.contains("Home Mac") && profile.label.contains("Personal"), profile.label)
        let meter = Sim.wait(app, "settings.accounts.window")
        Sim.until(15, "Same five-hour session in Settings") {
            meter.label.contains("5-hour window") && meter.label.contains("21% used") && meter.label.contains("Resets")
        }
        Sim.wait(app, "settings.accounts.weekly_all").tap()
        Sim.until(10, "Verified weekly reading") { meter.label.contains("38% used") }
        Sim.shot("settings-confirmed-limits")
        Sim.wait(app, "settings.done").tap()
        XCTAssertEqual(Sim.wait(app, "chat.title").label, title)
        XCTAssertTrue(Sim.wait(app, "approval.allow").isHittable)
    }
}
