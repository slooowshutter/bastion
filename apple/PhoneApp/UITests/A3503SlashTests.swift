import XCTest

@MainActor
final class A3503SlashTests: XCTestCase {
    private func chat() -> XCUIApplication {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--setup-failed"])
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.exists || chat.exists }
        (home.exists ? home : chat).tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        Sim.wait(app, "screen.chat", 10)
        let button = Sim.wait(app, "composer.attach", 15)
        Sim.until(10, "live composer") { button.isEnabled && button.isHittable }
        Sim.wait(app, "composer.text").tap()
        return app
    }

    func test_a3503_changesAndConfirmedNewChat() {
        let app = chat()
        app.typeText("/changes")
        let changes = Sim.wait(app, "composer.slash.changes")
        XCTAssertTrue(changes.isEnabled)
        Sim.shot("slash-changes")
        changes.tap()
        Sim.wait(app, "sheet.changes")
        Sim.wait(app, "changes.done").tap()
        Sim.wait(app, "composer.text").tap()
        app.typeText("/new")
        Sim.wait(app, "composer.slash.new").tap()
        Sim.wait(app, "sheet.chats")
        XCTAssertTrue(Sim.wait(app, "chat.new").isEnabled)
        XCTAssertFalse(Sim.element(app, "chat.welcome").exists)
    }

    func test_a3503_cancelKeepsThePromptAndReturnOpensTheTerminal() {
        let app = chat()
        app.typeText("/t")
        Sim.wait(app, "composer.slash.terminal")
        // The on-screen keyboard has no Escape key. Use the same cancel action
        // a phone-only user has, and the actual key with an attached keyboard.
        if app.keyboards.firstMatch.exists {
            Sim.wait(app, "composer.slash.text").tap()
        } else {
            app.typeKey(.escape, modifierFlags: [])
        }
        XCTAssertTrue(Sim.element(app, "composer.slash.terminal").waitForNonExistence(timeout: 10))
        let field = Sim.wait(app, "composer.text")
        XCTAssertEqual(field.value as? String, "/t")
        field.tap()
        app.typeText("erminal")
        Sim.wait(app, "composer.slash.terminal")
        if app.keyboards.firstMatch.exists {
            app.typeText("\n")
        } else {
            app.typeKey(.return, modifierFlags: [])
        }
        Sim.wait(app, "screen.terminal")
    }

    func test_a3503_useAsTextPreservesAnAgentCommand() {
        let app = chat()
        app.typeText("/model")
        Sim.wait(app, "composer.slash.text").tap()
        let field = Sim.wait(app, "composer.text")
        XCTAssertEqual(field.value as? String, "/model")
        field.tap()
        app.typeText(" help")
        XCTAssertEqual(field.value as? String, "/model help")
        XCTAssertFalse(Sim.element(app, "composer.slash.model").exists)
    }
}

extension A3503SlashTests {
    func test_a3503_fieldReturnOpensTheFirstEnabledRoute() {
        let app = chat()
        let field = Sim.wait(app, "composer.text")
        field.typeText("/terminal")
        Sim.wait(app, "composer.slash.terminal")
        if app.keyboards.firstMatch.exists {
            app.keyboards.firstMatch.buttons["Return"].tap()
        } else {
            field.typeKey(.return, modifierFlags: [])
        }
        Sim.wait(app, "screen.terminal")
    }
}
