import XCTest

@MainActor
final class A3552PhoneRailIdeasTests: XCTestCase {
    private func ready(draft: String? = nil) -> XCUIApplication {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--setup-failed"])
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.exists || chat.exists }
        (home.exists ? home : chat).tap()
        reveal(app, draft: draft)
        return app
    }

    private func reveal(_ app: XCUIApplication, draft: String? = nil) {
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        let field = Sim.wait(app, "composer.text")
        Sim.until(15, "Live chat") { field.isEnabled && field.isHittable }
        if let draft {
            field.tap()
            app.typeText(draft)
        }
        Sim.wait(app, "chat.menu").tap()
        Sim.wait(app, "drawer.rail").tap()
        Sim.wait(app, "rail.project.fixture.proj-fixture").tap()
        Sim.wait(app, "rail.title")
        Sim.wait(app, "rail.ideas").tap()
        Sim.wait(app, "rail.ideas.panel")
        XCTAssertTrue(Sim.wait(app, "rail.ideas").isSelected)
        Sim.wait(app, "rail.ideas.field")
    }

    func test_a3552_switchBackAndDismissPreservePrivateDrafts() {
        let chat = "Still editing this chat"
        let app = ready(draft: chat)
        let draft = "Idea still being typed"
        let field = Sim.wait(app, "rail.ideas.field")
        let send = Sim.wait(app, "rail.ideas.send")
        XCTAssertFalse(send.isEnabled)
        Sim.shot("rail-ideas")
        field.tap()
        field.typeText(draft)
        Sim.until(10, "Send stays above the keyboard") { send.isEnabled && send.isHittable }
        Sim.wait(app, "rail.needs").tap()
        Sim.wait(app, "rail.needs.panel")
        XCTAssertFalse(send.exists)
        Sim.wait(app, "rail.ideas").tap()
        Sim.until(10, "The unsent idea stays in its own field") { field.value as? String == draft }
        Sim.wait(app, "rail.back").tap()
        Sim.until(10, "Back leaves the rail only") {
            !Sim.element(app, "rail.ideas.panel").exists && Sim.element(app, "rail.home").isHittable
        }
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.35)).tap()
        Sim.until(10, "The chat draft is untouched") {
            let composer = Sim.element(app, "composer.text")
            return composer.isHittable && composer.value as? String == chat
        }
    }

    func test_a3552_returnAndSendEachSaveOnceAndRecentOpensTheIdea() {
        let app = ready()
        let field = Sim.wait(app, "rail.ideas.field")
        let send = Sim.wait(app, "rail.ideas.send")
        for title in ["Ideas on the go", "A note for tomorrow"] {
            field.tap()
            field.typeText(title)
            Sim.until(10, "Can save") { send.isEnabled && send.isHittable }
            if title == "Ideas on the go" { field.typeText("\n") } else { send.tap() }
            let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'rail.ideas.recent.' AND label BEGINSWITH %@", title))
            Sim.until(15, "Saved once and confirmed in Recent") {
                !send.isEnabled && rows.count == 1 && !rows.firstMatch.label.contains("Not sent yet")
            }
            if title == "A note for tomorrow" {
                if !rows.firstMatch.isHittable { field.swipeUp() }
                rows.firstMatch.tap()
                Sim.wait(app, "screen.idea")
            }
        }
    }

    func test_a3552_panelLinksOpenTheirRealPagesWithoutReplacingTheFullIdeasDraft() {
        let app = ready()
        let draft = "Full Ideas draft"
        for page in ["ideas", "talks", "asks"] {
            if page != "ideas" {
                Sim.wait(app, "ideas.menu").tap()
                reveal(app)
            }
            Sim.wait(app, "rail.ideas." + page).tap()
            Sim.wait(app, "screen.ideas")
            Sim.until(10, "The requested page is selected") { Sim.element(app, "ideas.page." + page).isSelected }
            if page == "ideas" {
                let field = Sim.wait(app, "ideas.field")
                field.tap()
                field.typeText(draft)
            }
        }
        Sim.wait(app, "ideas.page.ideas").tap()
        Sim.until(10, "The full Ideas draft survived the page changes") {
            Sim.element(app, "ideas.field").value as? String == draft
        }
    }
}
