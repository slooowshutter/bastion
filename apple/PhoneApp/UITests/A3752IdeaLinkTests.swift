import XCTest

@MainActor final class A3752IdeaLinkTests: XCTestCase {
    func test_a3752_copyAndReopenOnlyWithConfirmation() throws {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture"])
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || chat.isHittable }
        (home.isHittable ? home : chat).tap()
        Sim.wait(app, "drawer.ideas").tap()
        Sim.wait(app, "ideas.filter.ideas").tap()
        let id = "68c33936-b836-4ec9-b221-aeeeb8238287"
        let row = Sim.wait(app, "idea." + id, 20)
        if !row.isHittable { app.swipeUp() }
        row.tap()
        let title = Sim.wait(app, "idea.title").label
        XCTAssertTrue(Sim.wait(app, "idea.share").exists)
        Sim.wait(app, "idea.copyLink").tap()
        XCTAssertEqual(Sim.wait(app, "drawer.savedIdea", 10).label, "Copied a link to this idea")
        Sim.shot("copied-idea-link")
        Sim.wait(app, "back").tap()
        Sim.wait(app, "ideas.field")
        let url = try XCTUnwrap(URL(string: "bastion://idea/3f2b8c1e-5d4a-4e6f-9b7c-2a1d0e9f8c7b/" + id))
        func followLink() {
            app.open(url)
            let springboard = Sim.springboard
            let open = springboard.alerts.buttons["Open"]
            if open.waitForExistence(timeout: 3), springboard.alerts.firstMatch.label.contains("Bastion") {
                open.tap()
            }
            Sim.shot("idea-link-incoming")
        }
        followLink()
        let prompt = app.alerts.firstMatch
        XCTAssertTrue(prompt.waitForExistence(timeout: 10))
        prompt.buttons["Cancel"].tap()
        XCTAssertTrue(prompt.waitForNonExistence(timeout: 10))
        XCTAssertFalse(Sim.element(app, "idea.title").exists)
        followLink()
        XCTAssertTrue(prompt.waitForExistence(timeout: 10))
        prompt.buttons["Open in Ideas"].tap()
        XCTAssertEqual(Sim.wait(app, "idea.title", 10).label, title)
    }
}
