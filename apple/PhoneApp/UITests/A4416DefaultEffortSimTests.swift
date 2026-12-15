import XCTest

@MainActor
final class A4416DefaultEffortSimTests: XCTestCase {
    func test_a4416_defaultEffortAtAccessibilitySizeAndNoChangeToOpenChat() {
        continueAfterFailure = false
        let app = Sim.launch([
            "--fixture", "-phone.opensOnHome", "YES",
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"
        ])
        Sim.wait(app, "home.menu").tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        Sim.wait(app, "approval.dock")
        let composer = Sim.wait(app, "composer.model")
        Sim.until(20, "Model list ready") { composer.label.contains("Opus 5.5") }
        composer.tap()
        let settings = Sim.element(app, "composer.defaultModel")
        Sim.until(30, "Reach Default model at the end of the menu") {
            if settings.exists && settings.isHittable { return true }
            app.swipeUp(velocity: .fast)
            return settings.exists && settings.isHittable
        }
        settings.tap()
        let sheet = Sim.wait(app, "sheet.defaultModel")
        let row = Sim.wait(app, "settings.defaultModel.claude/")
        if !row.isHittable { sheet.swipeUp() }
        row.tap()
        let effort = Sim.wait(app, "settings.defaultEffort")
        if !effort.isHittable { sheet.swipeUp() }
        XCTAssertTrue(effort.label.contains("Effort"))
        XCTAssertEqual(effort.value as? String, "Agent default")
        effort.tap()
        Sim.wait(app, "settings.defaultEffort.high").tap()
        Sim.until(20, "The new effort is selected") { effort.value as? String == "High" }
        Sim.shot("default-effort-accessibility")
        effort.tap()
        Sim.wait(app, "settings.defaultEffort.default").tap()
        Sim.until(20, "Use the agent default again") { effort.value as? String == "Agent default" }
        Sim.wait(app, "defaultModel.done").tap()
        Sim.wait(app, "approval.dock")
        XCTAssertTrue(composer.label.contains("Opus 5.5"))
    }
}
