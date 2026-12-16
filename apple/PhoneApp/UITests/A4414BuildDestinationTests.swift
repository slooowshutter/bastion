import XCTest

@MainActor
final class A4414BuildDestinationTests: XCTestCase {
    func test_a4414_projectMenuKeepsTheIdeasMacAndAgentUntilExplicitStart() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "-build.lastProject", "gone", "-build.lastAgent", "codex"])
        Sim.until(30, "Dashboard or last chat") {
            Sim.element(app, "screen.home").exists || Sim.element(app, "chat.menu").exists
        }
        Sim.wait(app, Sim.element(app, "screen.home").exists ? "home.menu" : "chat.menu").tap()
        Sim.wait(app, "drawer.ideas").tap()
        Sim.wait(app, "ideas.filter.ideas").tap()
        let id = "68c33936-b836-4ec9-b221-aeeeb8238287"
        let row = Sim.wait(app, "idea.\(id)", 30)
        let from = row.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5))
        let to = row.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5))
        from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.3)
        Sim.wait(app, "idea.build.\(id)").tap()
        let mac = Sim.wait(app, "build.host")
        XCTAssertEqual(mac.label, "Runs on Home Mac")
        XCTAssertFalse(app.buttons["build.host"].exists)
        let project = Sim.wait(app, "build.project")
        XCTAssertEqual(project.value as? String, "fitfight")
        project.tap()
        let choice = app.buttons["bastion"].firstMatch
        XCTAssertTrue(choice.waitForExistence(timeout: 10))
        choice.tap()
        Sim.until(10, "Picked project") { project.value as? String == "bastion" }
        XCTAssertEqual(Sim.wait(app, "build.agent").value as? String, "Codex")
        XCTAssertEqual(mac.label, "Runs on Home Mac")
        XCTAssertFalse(Sim.element(app, "build.started").exists)
        Sim.shot("a4414-build-destination")
        Sim.wait(app, "build.start").tap()
        Sim.wait(app, "build.started")
    }
}
