import XCTest

@MainActor
final class A3669BuildProjectTests: XCTestCase {
    private func sheet(last: String) -> XCUIApplication {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "-build.lastProject", last])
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
        Sim.wait(app, "sheet.build")
        XCTAssertTrue(Sim.wait(app, "build.source").label.contains("Weekly leagues in FitFight"))
        return app
    }

    func test_a3669_namedProjectIsPickedWhenTheRememberedOneIsGone() {
        let app = sheet(last: "gone")
        XCTAssertEqual(Sim.wait(app, "build.project").value as? String, "fitfight")
        XCTAssertFalse(Sim.element(app, "build.useProject").exists)
        Sim.wait(app, "build.cancel").tap()
        Sim.wait(app, "ideas.filter.ideas")
        XCTAssertFalse(Sim.element(app, "build.started").exists)
    }

    func test_a3669_keepsLastPickUntilUseAndWaitsForStart() {
        let app = sheet(last: "proj-fixture")
        let project = Sim.wait(app, "build.project")
        XCTAssertEqual(project.value as? String, "bastion")
        let use = Sim.wait(app, "build.useProject")
        XCTAssertEqual(use.label, "Use fitfight")
        Sim.shot("build-use-project")
        use.tap()
        Sim.until(10, "FitFight selected") { project.value as? String == "fitfight" && !use.exists }
        XCTAssertFalse(Sim.element(app, "build.started").exists)
        Sim.wait(app, "build.start").tap()
        Sim.wait(app, "build.started")
    }
}
