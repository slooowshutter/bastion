import XCTest

/// The screens in fixture mode (`--fixture`: the fixture host of card A715
/// inside the app, through the real model and the real keyed connection).
/// No script is needed: `xcodebuild test ... -only-testing:
/// BastionPhoneUITests/A718SimTests/test_a718_simFixture<…>`.
extension A718SimTests {
    /// The workspaces, a tap on the row of the chat, the chat: send, a tab
    /// switch keeps the draft of each chat, the approval's two buttons and
    /// "Allow once".
    func test_a718_simFixtureChat() {
        let app = Sim.launch(["--fixture"])
        Sim.wait(app, "screen.workspaces", 30)
        Sim.shot("fixture-workspaces")
        Self.openChat(app, "workspace.fixture.ws-tie")
        Sim.wait(app, "approval.allow", 20, "(the approval of the sample chat)")
        Sim.wait(app, "approval.deny", 5)
        Sim.shot("fixture-chat")

        // A draft belongs to its chat.
        let tabs = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'chat.tab.'"))
        Sim.until(20, "the chat shows fewer than two tabs") { tabs.count >= 2 }
        let first = tabs.element(boundBy: 0).identifier
        let second = tabs.element(boundBy: 1).identifier
        XCTAssertTrue(Sim.element(app, first).isSelected, "the first tab is not the chat on screen")
        // A chat comes back at its newest: the approval at its end is in view.
        Sim.element(app, second).tap()
        Sim.until(20, "the second tab did not become the chat on screen") { Sim.element(app, second).isSelected }
        Sim.element(app, first).tap()
        Sim.until(20, "the first tab did not come back") { Sim.element(app, first).isSelected }
        Sim.until(20, "after a tab switch the chat is not at its newest (the approval is out of view)") {
            let allow = Sim.element(app, "approval.allow")
            return allow.exists && allow.isHittable
        }
        let field = Sim.wait(app, "composer.text")
        field.tap()
        field.typeText("draft of the first chat")
        Sim.element(app, second).tap()
        Sim.until(20, "the second tab did not become the chat on screen") { Sim.element(app, second).isSelected }
        Sim.until(10, "the draft of the first chat shows in the second") {
            !((Sim.element(app, "composer.text").value as? String) ?? "").contains("draft of the first chat")
        }
        Sim.element(app, first).tap()
        Sim.until(20, "the first tab did not come back") { Sim.element(app, first).isSelected }

        Sim.until(10, "the draft of the first chat is gone after the tab switch") {
            ((Sim.element(app, "composer.text").value as? String) ?? "").contains("draft of the first chat")
        }

        // Send: the field empties and the text shows in the chat.
        let send = Sim.wait(app, "composer.send")
        Sim.until(20, "Send stayed off") { send.isEnabled }
        send.tap()
        Sim.until(20, "the sent text does not show in the chat") {
            app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'draft of the first chat'")).count > 0
        }
        Sim.until(10, "the field kept the text after Send") {
            !((Sim.element(app, "composer.text").value as? String) ?? "").contains("draft of the first chat")
        }

        // The approval: "Allow once" answers, the card leaves.
        if !Sim.element(app, "approval.allow").isHittable { app.swipeUp() }
        Sim.wait(app, "approval.allow").tap()
        Sim.until(20, "the approval card stayed after Allow once") { !Sim.element(app, "approval.allow").exists }
    }

    /// The keyboard opens over the chat: the waiting approval at its end
    /// stays in view above the keyboard, and the message the owner sends
    /// comes into view (card A718 round two).
    func test_a718_simKeyboardKeepsNewestInView() {
        let app = Sim.launch(["--fixture"])
        Sim.wait(app, "screen.workspaces", 30)
        Self.openChat(app, "workspace.fixture.ws-tie")
        let allow = Sim.wait(app, "approval.allow", 20)
        Sim.until(20, "the approval is not in view when the chat opens") { allow.isHittable }
        Sim.wait(app, "composer.text").tap()
        let keyboard = app.keyboards.firstMatch
        Sim.until(10, "no keyboard") { keyboard.exists && keyboard.frame.height > 0 }
        Sim.until(10, "the keyboard hides the waiting approval") {
            Self.inView(allow, app, above: keyboard)
        }
        // As the owner does: with the keyboard up, another tab and back.
        let tabs = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'chat.tab.'"))
        Sim.until(20, "the chat shows fewer than two tabs") { tabs.count >= 2 }
        let first = tabs.element(boundBy: 0).identifier
        let second = tabs.element(boundBy: 1).identifier
        Sim.element(app, second).tap()
        Sim.until(20, "the second tab did not become the chat on screen") { Sim.element(app, second).isSelected }
        Sim.element(app, first).tap()
        Sim.until(20, "the first tab did not come back") { Sim.element(app, first).isSelected }
        if !keyboard.exists { Sim.element(app, "composer.text").tap() }
        Sim.until(10, "no keyboard after the tab switch") { keyboard.exists && keyboard.frame.height > 0 }
        Sim.until(10, "after a tab switch the keyboard hides the waiting approval") {
            Self.inView(allow, app, above: keyboard)
        }
        Sim.shot("chat-keyboard")
        Sim.element(app, "composer.text").typeText("keep me in view")
        let send = Sim.wait(app, "composer.send")
        Sim.until(20, "Send stayed off") { send.isEnabled }
        send.tap()
        let sent = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'keep me in view'")).firstMatch
        Sim.until(20, "the sent message is not in view above the keyboard") {
            Self.inView(sent, app, above: keyboard)
        }
    }

    /// `element` is drawn on screen, below the tabs and above `keyboard`
    /// (its frame, not `isHittable`, which throws for a row of a lazy list
    /// that left the screen).
    static func inView(_ element: XCUIElement, _ app: XCUIApplication, above keyboard: XCUIElement) -> Bool {
        guard element.exists else { return false }
        let frame = element.frame
        let top = Sim.element(app, "chat.tab.\(Self.firstTabID(app))").frame.maxY
        let bottom = keyboard.exists ? keyboard.frame.minY : app.frame.maxY
        return !frame.isEmpty && frame.minY >= top && frame.maxY <= bottom
    }

    static func firstTabID(_ app: XCUIApplication) -> String {
        let id = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'chat.tab.'")).element(boundBy: 0).identifier
        return String(id.dropFirst("chat.tab.".count))
    }

    /// The terminal in fixture mode: typed keys come back from the fixture
    /// host; a pinch and a double tap change no size; "Fit to this phone"
    /// gives the terminal the phone's size; a tab shows its own terminal.
    func test_a718_simFixtureTerminal() {
        let app = Sim.launch(["--fixture"])
        Sim.wait(app, "screen.workspaces", 30)
        Self.openChat(app, "workspace.fixture.ws-tie")
        Sim.wait(app, "open-terminal").tap()
        Sim.wait(app, "screen.terminal", 20)
        let view = Sim.wait(app, "terminal.view", 20)
        let tabs = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'terminal.tab.'"))
        Sim.until(20, "the terminal shows fewer than two tabs") { tabs.count >= 2 }
        let first = tabs.element(boundBy: 0).identifier
        let second = tabs.element(boundBy: 1).identifier
        let text = { (view.value as? String) ?? "" }
        Sim.until(20, "the first terminal does not show its sample") { text().contains("competitionRank") }
        Sim.shot("fixture-terminal")
        guard let start = Sim.terminalSize(view) else { return XCTFail("the terminal says no size: \(text().prefix(80))") }

        // A pinch and a double tap only scale the drawing.
        view.pinch(withScale: 2.0, velocity: 1.0)
        view.doubleTap()
        XCTAssertEqual(Sim.terminalSize(view), start, "a pinch or a double tap changed the size")

        // "Fit to this phone" first, with no keyboard: the size of the phone,
        // told back by the host.
        let expected = Sim.expectedFit(view, app)
        Sim.wait(app, "terminal.fit").tap()
        Sim.until(20, "Fit to this phone did not change the size (\(start))") {
            Sim.terminalSize(view).map { $0 != start } ?? false
        }
        XCTAssertTrue(
            Sim.isFit(Sim.terminalSize(view), expected),
            "after Fit the terminal is \(Sim.terminalSize(view) ?? "no size"), not the fit of its view \(expected)")
        let fitted = Sim.terminalSize(view)
        Sim.wait(app, "key.esc").tap()

        // Typed keys come back (the fixture host sends them back as a shell
        // echoes). While the keyboard is up the caret blinks, so XCTest does
        // not see the app idle: the keyboard goes down at once after.
        Sim.withoutIdleWaits(app) {
            view.tap()
            Sim.until(10, "no keyboard") { app.keyboards.firstMatch.exists }
            app.typeText("pwtyped")
            Sim.wait(app, "key.keyboard").tap()
        }
        Sim.until(20, "the typed keys did not come back") { text().contains("pwtyped") }
        Sim.until(10, "the keyboard stayed up") { !app.keyboards.firstMatch.exists }
        XCTAssertEqual(Sim.terminalSize(view), fitted, "typing or the keyboard changed the size")

        // A tab shows its own terminal, and the first comes back with its own.
        Sim.element(app, second).tap()
        Sim.until(20, "the second tab did not become the one on screen") { Sim.element(app, second).isSelected }
        Sim.until(20, "the second tab shows the first terminal") { !text().contains("competitionRank") }
        Sim.element(app, first).tap()
        Sim.until(20, "the first tab did not come back with its terminal") {
            Sim.element(app, first).isSelected && text().contains("competitionRank")
        }
    }
}
