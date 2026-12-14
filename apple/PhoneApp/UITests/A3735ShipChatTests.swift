import XCTest

@MainActor
final class A3735ShipChatTests: XCTestCase {
    private func dashboard() -> XCUIApplication {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture"])
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || chat.isHittable }
        if !home.isHittable {
            chat.tap()
            Sim.wait(app, "drawer.dashboard").tap()
        }
        return app
    }

    private func reveal(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        let button = Sim.wait(app, id)
        for _ in 0..<4 where !button.isHittable { app.swipeUp() }
        XCTAssertTrue(button.isHittable, id)
        return button
    }

    func test_a3735_verifiedReviewOpensItsOnlyChatWithoutMerging() {
        let app = dashboard()
        reveal(app, "home.ship.fixture/ws-glossary").tap()
        Sim.wait(app, "ship.chat")
        let checks = Sim.wait(app, "ship.checks.toggle")
        XCTAssertTrue(checks.label.contains("#205") && checks.label.contains("All 3 passed"), checks.label)
        Sim.wait(app, "ship.merge")
        XCTAssertFalse(Sim.element(app, "ship.merged").exists)
        let button = reveal(app, "ship.chat")
        Sim.shot("ship-open-chat")
        button.tap()
        Sim.until(15, "Ship closes on the glossary chat") {
            !Sim.element(app, "ship.title").exists && Sim.element(app, "chat.title").label.contains("Police Nationale glossary")
        }
        XCTAssertFalse(app.alerts.firstMatch.exists)
    }

    func test_a3735_multipleChatsRequireChoiceAndLeaveApprovalAndDraftUntouched() {
        let app = dashboard()
        Sim.wait(app, "home.menu").tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        Sim.wait(app, "approval.allow")
        let composer = Sim.wait(app, "composer.text")
        let draft = "Keep the pending decision"
        composer.tap()
        app.typeText(draft)
        let title = Sim.wait(app, "chat.title")
        func choose(_ name: String) {
            title.tap()
            Sim.wait(app, "chats.ship").tap()
            Sim.wait(app, "ship.create")
            reveal(app, "ship.chat").tap()
            let choice = app.buttons[name].firstMatch
            XCTAssertTrue(choice.waitForExistence(timeout: 10), name)
            XCTAssertTrue(app.buttons["Review before merge"].firstMatch.exists)
            XCTAssertFalse(Sim.element(app, "ship.form").exists)
            Sim.shot("ship-chat-choice")
            choice.tap()
            Sim.until(15, "Only the selected chat opens") { title.isHittable && title.label.contains(name) }
        }
        choose("Tie badge copy")
        choose("Tie-break rule")
        Sim.until(15, "No approval or draft was sent") {
            composer.value as? String == draft && Sim.element(app, "approval.allow").isHittable
        }
    }
}
