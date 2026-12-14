import XCTest

@MainActor
final class A3953ComposerFocusTests: XCTestCase {
    func test_a3953_drawerSearchCommandsAndSettingsLeaveDraftAndApprovalIntact() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture"])
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || chat.isHittable }
        (home.isHittable ? home : chat).tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        let approval = Sim.wait(app, "approval.allow")
        let composer = Sim.wait(app, "composer.text")
        let keyboard = app.keyboards.firstMatch
        let draft = "Keep this draft"

        func returnedToDraft() {
            Sim.until(15, "Chat resumes with the same draft and approval, without refocusing") {
                chat.isHittable && composer.isHittable && composer.value as? String == draft
                    && approval.isHittable && !keyboard.exists
            }
        }

        composer.tap()
        app.typeText(draft)
        Sim.until(10, "Composer has the keyboard") {
            keyboard.exists && composer.value as? String == draft && approval.isHittable
        }
        chat.tap()
        let settings = Sim.wait(app, "drawer.settings")
        Sim.until(10, "The drawer releases the chat keyboard") { settings.isHittable && !keyboard.exists }
        settings.tap()
        let done = Sim.wait(app, "settings.done")
        Sim.wait(app, "settings.usage")
        let settingsKeyboard = keyboard.exists
        Sim.shot("composer-settings")
        XCTAssertFalse(settingsKeyboard)
        done.tap()
        returnedToDraft()

        composer.tap()
        Sim.until(10, "Tap to resume typing") { keyboard.exists }
        chat.tap()
        Sim.wait(app, "drawer.search.focus").tap()
        Sim.until(10, "Drawer search has the keyboard") { keyboard.exists }
        app.typeText("badge cop")
        Sim.wait(app, "drawer.result.fixture.ws-tie.tab-badge")
        XCTAssertTrue(keyboard.exists)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: 0.35)).tap()
        returnedToDraft()

        composer.tap()
        Sim.until(10, "Resume typing before commands") { keyboard.exists }
        Sim.wait(app, "chat.commands").tap()
        Sim.wait(app, "commands.search")
        Sim.until(10, "Commands has the keyboard") { keyboard.exists }
        app.typeText("badge cop")
        Sim.wait(app, "drawer.result.fixture.ws-tie.tab-badge")
        Sim.wait(app, "commands.cancel").tap()
        returnedToDraft()

        composer.tap()
        Sim.until(10, "Resume typing before swiping") { keyboard.exists }
        func swipe(_ distance: CGFloat, velocity: XCUIGestureVelocity) {
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: 0.27))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: distance, dy: 0)),
                        withVelocity: velocity, thenHoldForDuration: 0.3)
        }
        // Even a short drag can land on the rail at XCTest’s default slow velocity.
        swipe(24, velocity: XCUIGestureVelocity(rawValue: 40))
        XCTAssertTrue(keyboard.exists && chat.isHittable)
        swipe(105, velocity: .slow)
        Sim.wait(app, "rail.home")
        Sim.until(10, "The rail releases the chat keyboard") { !keyboard.exists }
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.35)).tap()
        returnedToDraft()
    }
}
