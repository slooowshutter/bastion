import XCTest

@MainActor final class A4027ChatSearchTests: XCTestCase {
    func test_a4027_overlayOpensTheExactChatWithWordsFromItsWorkspaceAndTitle() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture"])
        let home = Sim.element(app, "home.commands")
        let chat = Sim.element(app, "chat.commands")
        Sim.until(30, "Commands available") { home.isHittable || chat.isHittable }
        (home.isHittable ? home : chat).tap()
        Sim.wait(app, "commands.search")
        Sim.until(10, "Search is focused") { app.keyboards.firstMatch.exists }
        app.typeText("standings badge")
        let result = Sim.wait(app, "drawer.result.fixture.ws-tie.tab-badge")
        XCTAssertTrue(result.label.contains("Standings tie-break") && result.label.contains("Tie badge copy"))
        XCTAssertFalse(Sim.element(app, "drawer.result.fixture.ws-tie.tab-review").exists)
        result.tap()
        Sim.wait(app, "chat.title").tap()
        let tab = Sim.wait(app, "chat.tab.tab-badge")
        Sim.until(10, "Badge chat selected") { tab.isSelected }
        XCTAssertFalse(Sim.wait(app, "chat.tab.tab-rule").isSelected)
    }
}
