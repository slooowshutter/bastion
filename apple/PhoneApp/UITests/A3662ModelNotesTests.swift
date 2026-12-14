import XCTest

@MainActor
final class A3662ModelNotesTests: XCTestCase {
    private func chat() -> XCUIApplication {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture"])
        let home = Sim.element(app, "home.menu")
        let menu = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || menu.isHittable }
        (home.isHittable ? home : menu).tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        Sim.wait(app, "approval.dock")
        Sim.until(15, "Current model") { Sim.element(app, "composer.model").label.contains("Opus 5.5") }
        return app
    }

    func test_a3662_modelNotesAndSlashSheetKeepTheExistingChatAndRequest() {
        let app = chat()
        Sim.wait(app, "composer.model").tap()
        let sonnet = app.buttons["Sonnet 5.5"].firstMatch
        XCTAssertTrue(sonnet.waitForExistence(timeout: 10))
        Sim.shot("model-descriptions")
        sonnet.tap()
        Sim.until(15, "Updated existing chat") { Sim.element(app, "composer.model").label.contains("Sonnet 5.5") }
        Sim.wait(app, "approval.dock")
        let composer = Sim.wait(app, "composer.text")
        composer.tap()
        composer.typeText("/model")
        let slash = Sim.wait(app, "composer.slash.model")
        Sim.until(10, "Slash models ready") { slash.isEnabled }
        slash.tap()
        Sim.wait(app, "sheet.slashModel")
        let opus = app.buttons["Opus 5.5"].firstMatch
        XCTAssertTrue(opus.waitForExistence(timeout: 10))
        XCTAssertEqual(opus.value as? String, "Deep work")
        opus.tap()
        Sim.until(15, "Slash selection") { Sim.element(app, "composer.model").label.contains("Opus 5.5") }
        Sim.wait(app, "approval.dock")
    }

    func test_a3662_otherAgentStartsAFreshChatAndDefaultOnlyAppliesToTheNextOne() {
        let app = chat()
        Sim.wait(app, "composer.model").tap()
        Sim.wait(app, "composer.newChat.codex/").tap()
        Sim.until(15, "Fresh conversation") {
            !Sim.element(app, "approval.dock").exists && Sim.element(app, "composer.model").label.contains("Default")
        }
        Sim.wait(app, "composer.model").tap()
        XCTAssertTrue(app.buttons["GPT-6-Astra"].firstMatch.waitForExistence(timeout: 10))
        Sim.wait(app, "composer.defaultModel").tap()
        Sim.wait(app, "settings.defaultModel.codex/gpt-6-astra").tap()
        Sim.wait(app, "defaultModel.done").tap()
        XCTAssertTrue(Sim.wait(app, "composer.model").label.contains("Default"))
        Sim.wait(app, "chat.title").tap()
        Sim.wait(app, "chat.new").tap()
        Sim.until(20, "New default model") { Sim.element(app, "composer.model").label.contains("GPT-6-Astra") }
        Sim.wait(app, "chat.title").tap()
        Sim.wait(app, "chat.tab.tab-rule").tap()
        Sim.wait(app, "approval.dock")
    }
}
