import XCTest

@MainActor
final class A3215NewWorkspaceMessageTests: XCTestCase {
    private func sheet() -> XCUIApplication {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture"])
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || chat.isHittable }
        (home.isHittable ? home : chat).tap()
        Sim.wait(app, "drawer.newWorkspace").tap()
        Sim.wait(app, "newWorkspace.project.proj-fixture")
        return app
    }

    func test_a3215_createStartsTheSelectedWorkspaceAndSendsOneMessage() {
        let app = sheet()
        Sim.wait(app, "newWorkspace.withMessage").tap()
        let create = Sim.wait(app, "newWorkspace.create")
        XCTAssertFalse(create.isEnabled)
        Sim.wait(app, "newWorkspace.target").tap()
        let target = app.buttons["bastion · Home Mac"]
        XCTAssertTrue(target.waitForExistence(timeout: 10))
        target.tap()
        let model = Sim.wait(app, "newWorkspace.model")
        Sim.until(15, "host model choices") { model.isEnabled }
        model.tap()
        let sonnet = app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", "Sonnet 5.5")).firstMatch
        XCTAssertTrue(sonnet.waitForExistence(timeout: 10))
        sonnet.tap()
        XCTAssertFalse(create.isEnabled)
        Sim.wait(app, "newWorkspace.prompt").tap()
        let message = "Review the workspace setup"
        app.typeText(message)
        Sim.until(10, "Create stays available above the keyboard") { create.isEnabled && create.isHittable }
        Sim.shot("workspace-first-message")
        create.tap()
        XCTAssertTrue(Sim.element(app, "sheet.newWorkspace").waitForNonExistence(timeout: 25))
        Sim.until(25, "one first message in the new chat") {
            Sim.element(app, "screen.chat").exists &&
                app.staticTexts.matching(NSPredicate(format: "label == %@", message)).count == 1
        }
        let selected = Sim.wait(app, "composer.model")
        Sim.until(10, "new chat uses the selected host model") { selected.label.contains("Sonnet 5.5") }
        Sim.shot("workspace-first-chat")
    }

    func test_a3215_projectTapStillStartsAnEmptyWorkspace() {
        let app = sheet()
        Sim.wait(app, "newWorkspace.project.proj-fitfight").tap()
        let starter = app.buttons["Review the changes on this branch"]
        XCTAssertTrue(starter.waitForExistence(timeout: 25))
        XCTAssertTrue(Sim.element(app, "screen.chat").exists)
    }
}
