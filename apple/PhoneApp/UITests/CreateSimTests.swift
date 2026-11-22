import XCTest

/// The phone makes a workspace and a chat (owner, 21 Nov 2026), in fixture
/// mode: `xcodebuild test ... -only-testing:PitwallPhoneUITests/A718SimTests/test_simFixtureNewWorkspaceAndChat`.
/// With `TEST_RUNNER_SHOTS=<folder>` it saves a picture of each step.
extension A718SimTests {
    func test_simFixtureNewWorkspaceAndChat() {
        let app = Sim.launch(["--fixture"])
        Sim.wait(app, "screen.workspaces", 30)
        Sim.shot("new-01-list")

        // "New workspace" lists the projects of the Mac.
        Sim.wait(app, "workspaces.new").tap()
        Sim.wait(app, "sheet.newWorkspace", 20)
        Sim.wait(app, "newWorkspace.project.proj-fixture", 10)
        Sim.wait(app, "newWorkspace.project.proj-fitfight", 10)
        Sim.shot("new-02-sheet")

        // A tap makes it and opens it; it sets up, then its first chat starts.
        Sim.element(app, "newWorkspace.project.proj-fixture").tap()
        Sim.until(30, "the new workspace did not open") {
            Sim.element(app, "screen.start").exists || Sim.element(app, "screen.chat").exists
        }
        if Sim.element(app, "screen.start").exists { Sim.shot("new-03-setting-up") }
        Sim.wait(app, "screen.chat", 30, "(the first chat of the new workspace)")
        Sim.wait(app, "composer.text", 20)
        let tabs = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'chat.tab.'"))
        Sim.until(20, "the new workspace does not show its one chat") { tabs.count == 1 }
        Sim.shot("new-04-first-chat")

        // "+" of the tabs adds a second chat and puts it on screen.
        let first = tabs.element(boundBy: 0).identifier
        Sim.wait(app, "chat.new").tap()
        Sim.until(20, "\"+\" made no second tab") { tabs.count == 2 }
        Sim.until(20, "the new tab is not the chat on screen") { Self.newTab(tabs, besides: [first])?.isSelected == true }
        Sim.shot("new-05-second-chat")
        Self.send(app, "Make the leaderboard sort ties by user id")
        Sim.until(20, "the sent text does not show in the new chat") {
            app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'leaderboard sort ties'")).count > 0
        }
        Sim.shot("new-06-sent")

        // Back on the list, the new workspace is there.
        Sim.wait(app, "back").tap()
        Sim.wait(app, "screen.workspaces", 20)
        Sim.until(20, "the list does not show the new workspace") {
            app.descendants(matching: .any).matching(NSPredicate(format: "identifier ENDSWITH '.made-1'")).count == 1
        }
        Sim.shot("new-07-list-after")
    }

    /// "+" in a workspace that has chats: a new tab, on screen.
    func test_simFixturePlusAddsAChat() {
        let app = Sim.launch(["--fixture"])
        Self.openChat(app, "workspace.fixture.ws-tie")
        let tabs = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'chat.tab.'"))
        Sim.until(20, "the sample chat shows fewer than two tabs") { tabs.count >= 2 }
        let before = tabs.allElementsBoundByIndex.map(\.identifier)
        Sim.wait(app, "chat.new").tap()
        Sim.until(20, "\"+\" made no new tab") { tabs.count == before.count + 1 }
        Sim.until(20, "the new tab is not the chat on screen") { Self.newTab(tabs, besides: before)?.isSelected == true }
        Sim.shot("plus-01-new-tab")
    }

    /// The model and effort menus of the composer: a pick changes the chat.
    func test_simFixtureModelMenuPicks() {
        let app = Sim.launch(["--fixture"])
        Self.openChat(app, "workspace.fixture.ws-tie")
        let model = Sim.wait(app, "composer.model", 20)
        Sim.until(20, "the model menu does not say Opus 5.5") { model.label.contains("Opus 5.5") }
        model.tap()
        let sonnet = app.buttons["Sonnet 5.5"]
        Sim.until(20, "the model menu shows no Sonnet 5.5") { sonnet.exists }
        Sim.shot("menu-01-models")
        sonnet.tap()
        Sim.until(20, "the model did not change to Sonnet 5.5") { Sim.element(app, "composer.model").label.contains("Sonnet 5.5") }

        let effort = Sim.wait(app, "composer.effort", 20)
        effort.tap()
        let high = app.buttons["High"]
        Sim.until(20, "the effort menu shows no High") { high.exists }
        Sim.shot("menu-02-efforts")
        high.tap()
        Sim.until(20, "the effort did not change to High") { Sim.element(app, "composer.effort").label.hasSuffix("High") }
        Sim.shot("menu-03-picked")
    }

    /// The tab that is not one of `besides`: the chat that "+" made.
    static func newTab(_ tabs: XCUIElementQuery, besides: [String]) -> XCUIElement? {
        tabs.allElementsBoundByIndex.first { !besides.contains($0.identifier) }
    }
}

