import XCTest

@MainActor final class A4512AccountModeTests: XCTestCase {
    func test_a4512_explicitCheckAutomaticAndAccountOrderOnTheSameMac() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-account-priority"])
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.exists || chat.exists }
        (home.exists ? home : chat).tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        let approval = Sim.wait(app, "approval.allow")
        func openAccount() {
            chat.tap()
            Sim.wait(app, "drawer.settings").tap()
            Sim.wait(app, "sheet.settings")
        }
        openAccount()
        let scope = "settings.accounts.mode."
        let check = Sim.wait(app, scope + "check")
        let ordered = Sim.element(app, scope + "ordered")
        let automatic = Sim.element(app, scope + "most-room")
        XCTAssertFalse(ordered.exists || automatic.exists)
        XCTAssertTrue(check.label.contains("Personal") && check.label.contains("Home Mac"))
        if !check.isHittable { app.swipeUp() }
        check.tap()
        Sim.until(15, "Checked account order") { ordered.exists && ordered.isSelected && automatic.isEnabled }
        if !automatic.isHittable { app.swipeUp() }
        automatic.tap()
        let message = Sim.wait(app, scope + "message")
        Sim.until(15, "Verified Automatic") { automatic.isSelected && message.label.contains("Automatic") }
        XCTAssertTrue(Sim.wait(app, "settings.accounts.first").label.contains("Claude account b"))
        Sim.shot("iphone-automatic-new-chats")
        Sim.wait(app, "settings.done").tap()
        Sim.until(15, "The original chat still needs approval") { approval.isHittable }
        openAccount()
        Sim.until(15, "A new visit requires a fresh check") { check.exists && !automatic.exists && !message.exists }
        if !check.isHittable { app.swipeUp() }
        check.tap()
        Sim.until(15, "The Mac remembers Automatic") { automatic.exists && automatic.isSelected && ordered.isEnabled }
        if !ordered.isHittable { app.swipeUp() }
        ordered.tap()
        Sim.until(15, "Confirmed account order restored") { ordered.isSelected && message.exists }
        Sim.wait(app, "settings.done").tap()
        Sim.until(15, "The same approval is still there") { approval.isHittable }
    }
}
