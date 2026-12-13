import XCTest

@MainActor
final class A3179SettingsAccountsUITests: XCTestCase {
    func test_a3179_windowsAndUsageKeepTheSettingsRoutes() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture"])
        Sim.until(30, "Dashboard or last chat") {
            Sim.element(app, "home.menu").exists || Sim.element(app, "chat.menu").exists
        }
        Sim.wait(app, Sim.element(app, "home.menu").exists ? "home.menu" : "chat.menu").tap()
        Sim.wait(app, "drawer.settings").tap()
        Sim.wait(app, "sheet.settings")
        let week = Sim.wait(app, "settings.accounts.weekly_all")
        week.tap()
        Sim.until(10, "The weekly account window is selected") { week.isSelected }
        Sim.shot("settings-accounts")
        let usage = Sim.wait(app, "settings.usage")
        if !usage.isHittable { app.swipeUp() }
        usage.tap()
        Sim.wait(app, "sheet.usage")
        Sim.wait(app, "usage.period")
        Sim.wait(app, "usage.done").tap()
        Sim.wait(app, "sheet.settings")
        for id in ["voice", "machines", "network", "appearance", "notifications"] {
            Sim.wait(app, "settings." + id)
        }
        Sim.wait(app, "settings.done").tap()
        Sim.until(10, "Settings closes") { !Sim.element(app, "sheet.settings").exists }
    }
}
