import XCTest

@MainActor
final class A4037HomeTalkTests: XCTestCase {
    func test_a4037_startFromTheFooterAndReopenTheSameMutedTalkFromTheHeader() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-talk-controls"])
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || chat.isHittable }
        if !home.isHittable {
            chat.tap()
            Sim.wait(app, "drawer.dashboard").tap()
        }
        let start = Sim.wait(app, "home.start")
        Sim.until(15, "A paired project is ready") { start.isEnabled && start.isHittable }
        start.tap()
        Sim.wait(app, "newWorkspace.target").tap()
        let project = app.buttons["bastion · Home Mac"]
        XCTAssertTrue(project.waitForExistence(timeout: 10))
        project.tap()
        let prompt = Sim.wait(app, "newWorkspace.prompt")
        let draft = "Keep the workspace draft"
        prompt.tap()
        app.typeText(draft)
        Sim.wait(app, "newWorkspace.close").tap()
        Sim.until(10, "The unsent draft stays on Home") { start.isHittable && start.label.contains("draft") }

        let header = Sim.wait(app, "home.talk.header")
        let footer = Sim.wait(app, "home.talk.footer")
        Sim.wait(app, "home.commands").tap()
        let cancel = Sim.wait(app, "commands.cancel")
        Sim.until(10, "Commands cover the Talk shortcuts") { !header.isHittable && !footer.isHittable }
        cancel.tap()
        Sim.until(10, "Both shortcuts return") { header.isHittable && footer.isHittable && !app.keyboards.firstMatch.exists }
        app.swipeUp()
        XCTAssertEqual(footer.label, "Talk")
        XCTAssertTrue(header.isHittable && footer.isHittable)
        Sim.shot("home-talk-scrolled")
        footer.tap()
        Sim.wait(app, "talk.expand").tap()
        Sim.wait(app, "talk.mute").tap()
        Sim.wait(app, "talk.dismiss").tap()
        Sim.wait(app, "ideas.menu").tap()
        Sim.wait(app, "drawer.dashboard").tap()
        Sim.until(10, "Home opens the running talk") {
            header.isHittable && header.label == "Talking" && footer.label == "Talking"
        }
        Sim.shot("home-talk-active")
        header.tap()
        Sim.wait(app, "talk.expand").tap()
        XCTAssertEqual(Sim.wait(app, "talk.mute").label, "Unmute")
        Sim.wait(app, "talk.endNow").tap()
        XCTAssertTrue(app.staticTexts["Talk ended"].waitForExistence(timeout: 10))
        XCTAssertFalse(Sim.element(app, "talk.openSaved").exists)
        Sim.wait(app, "talk.dismiss").tap()
        Sim.wait(app, "ideas.menu").tap()
        Sim.wait(app, "drawer.dashboard").tap()
        Sim.until(10, "Return to the same draft after ending") { start.isHittable && footer.label == "Talk" }
        start.tap()
        Sim.wait(app, "home.start.review")
        XCTAssertEqual(prompt.value as? String, draft)
        Sim.wait(app, "newWorkspace.close").tap()
    }
}
