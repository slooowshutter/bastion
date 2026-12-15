import XCTest

@MainActor
final class A3856TalkControlsTests: XCTestCase {
    func test_a3856_minimizeWhileMutedAndEndWithoutInventingASavedIdea() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-talk-controls"])
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || chat.isHittable }
        (home.isHittable ? home : chat).tap()
        Sim.wait(app, "drawer.ideas").tap()
        Sim.wait(app, "ideas.filter.ideas").tap()
        Sim.wait(app, "talk.start").tap()
        Sim.wait(app, "talk.expand").tap()
        Sim.wait(app, "talk.elapsed")
        XCTAssertTrue(app.staticTexts["Talking with Bastion"].exists)
        let recent = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Should the list work offline?"))
        let old = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "I need a list for my train ride."))
        XCTAssertTrue(recent.firstMatch.exists)
        XCTAssertFalse(old.firstMatch.exists)
        Sim.shot("talk-compact-session")
        Sim.wait(app, "talk.mute").tap()
        Sim.wait(app, "talk.dismiss").tap()
        Sim.wait(app, "talk.expand").tap()
        Sim.wait(app, "talk.elapsed")
        XCTAssertEqual(Sim.wait(app, "talk.mute").label, "Unmute")
        Sim.shot("talk-compact-muted")
        Sim.wait(app, "talk.mute").tap()
        Sim.wait(app, "talk.endNow").tap()
        XCTAssertTrue(app.staticTexts["Talk ended"].waitForExistence(timeout: 10))
        XCTAssertFalse(Sim.element(app, "talk.openSaved").exists)
        Sim.wait(app, "talk.dismiss").tap()
        Sim.wait(app, "talk.start")
    }
}
