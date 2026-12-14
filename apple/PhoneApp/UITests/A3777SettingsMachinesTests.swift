import XCTest

@MainActor
final class A3777SettingsMachinesTests: XCTestCase {
    func test_a3777_machinesInSettingsHasTheMacTerminalAndReturnsToTheSameChat() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-machine-load"])
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || chat.isHittable }
        (home.isHittable ? home : chat).tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        Sim.wait(app, "approval.allow")
        let title = Sim.wait(app, "chat.title").label
        chat.tap()
        Sim.wait(app, "drawer.settings").tap()
        let profile = Sim.wait(app, "settings.profile").label
        let machines = Sim.wait(app, "settings.machines")
        if !machines.isHittable { app.swipeUp() }
        machines.tap()
        let terminal = Sim.wait(app, "machines.terminal.fixture")
        Sim.until(15, "Terminal is available for the verified Mac") {
            terminal.isEnabled && terminal.label.contains("Home Mac")
        }
        if !terminal.isHittable { app.swipeUp() }
        XCTAssertTrue(terminal.isHittable)
        XCTAssertFalse(Sim.element(app, "machines.terminal.status").exists)
        Sim.shot("settings-machine-terminal")
        Sim.wait(app, "machines.done").tap()
        XCTAssertEqual(Sim.wait(app, "settings.profile").label, profile)
        Sim.wait(app, "settings.done").tap()
        XCTAssertEqual(Sim.wait(app, "chat.title").label, title)
        XCTAssertTrue(Sim.wait(app, "approval.allow").isHittable)
    }
}
