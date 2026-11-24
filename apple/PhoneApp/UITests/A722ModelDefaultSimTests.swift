import XCTest

extension A718SimTests {
    /// A fresh Codex chat, a saved default, and + use the same picker on iPhone.
    func test_a722_codexAndDefaultModel() {
        let app = Sim.launch(["--fixture"])
        Self.openChat(app, "workspace.fixture.ws-tie")
        let tabs = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'chat.tab.'"))
        let before = tabs.allElementsBoundByIndex.map(\.identifier)
        Sim.wait(app, "composer.model", 20).tap()
        let codex = Sim.wait(app, "composer.newChat.codex/", 20)
        Sim.shot("phone-model-picker")
        codex.tap()
        Sim.until(20, "Codex did not start a fresh conversation") {
            tabs.count == before.count + 1 && Self.newTab(tabs, besides: before)?.isSelected == true
        }
        Sim.wait(app, "composer.model", 20).tap()
        XCTAssertTrue(app.buttons["GPT-6-Astra"].waitForExistence(timeout: 20), "the fresh Codex chat has no named GPT models")
        Sim.shot("phone-model-picker-codex")
        Sim.wait(app, "composer.defaultModel", 20).tap()
        let defaults = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'settings.defaultModel.codex/'"))
        Sim.until(20, "settings shows no GPT models") { defaults.count > 0 }
        Sim.wait(app, "settings.defaultModel.codex/gpt-6-astra", 20).tap()
        Sim.shot("phone-settings")
        Sim.wait(app, "defaultModel.done", 20).tap()
        let count = tabs.count
        Sim.wait(app, "chat.new", 20).tap()
        Sim.until(20, "+ did not start another empty conversation") { tabs.count == count + 1 }
        Sim.until(20, "+ did not use the saved GPT model") {
            Sim.element(app, "composer.model").label.contains("GPT-6-Astra")
        }
        Sim.shot("phone-default-gpt")
    }
}
