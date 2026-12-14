import XCTest

@MainActor
final class A3896AskChatTests: XCTestCase {
    func test_a3896_startedAskSelectsItsOwnTabAndKeepsTheOtherDraft() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-ask-chat"])
        let home = Sim.element(app, "home.menu")
        let menu = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || menu.isHittable }
        (home.isHittable ? home : menu).tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        let approval = Sim.wait(app, "approval.allow")
        let composer = Sim.wait(app, "composer.text")
        let draft = "Keep this question for later"
        composer.tap()
        app.typeText(draft)
        Sim.until(10, "Unsent question") { composer.value as? String == draft }

        menu.tap()
        Sim.wait(app, "drawer.ideas").tap()
        Sim.wait(app, "ideas.page.asks").tap()
        let started = Sim.wait(app, "ask.9f1d2c3b-4a5e-4f60-8a7b-1c2d3e4f5a03")
        for _ in 0..<4 where !started.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(started.label.contains("Weekly leagues in FitFight"))
        Sim.shot("asks-recorded-chat")
        started.tap()

        Sim.until(20, "The build opened a different chat") {
            menu.isHittable && composer.isHittable && composer.value as? String != draft && !approval.exists
        }
        Sim.wait(app, "chat.title").tap()
        let build = Sim.wait(app, "chat.tab.tab-badge")
        let original = Sim.wait(app, "chat.tab.tab-rule")
        Sim.until(10, "The older build tab is selected") { build.isSelected && !original.isSelected }
        Sim.shot("asks-selected-tab")
        original.tap()
        Sim.until(15, "The previous chat still has the draft and pending request") {
            approval.exists && composer.isHittable && composer.value as? String == draft
        }
    }
}
