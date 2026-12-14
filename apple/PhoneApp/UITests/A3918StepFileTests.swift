import XCTest

@MainActor
final class A3918StepFileTests: XCTestCase {
    func test_a3918_explicitStepChangesOpenOnlyItsDiffAndKeepTheDraftAndDisclosure() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-branch-history", "--fixture-step-file"])
        let home = Sim.element(app, "home.menu")
        let menu = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || menu.isHittable }
        (home.isHittable ? home : menu).tap()
        Sim.wait(app, "drawer.workspace.fixture.acc448d2-8d37-45ee-a147-a9b4e6493826").tap()
        Sim.wait(app, "chat.changes")
        let composer = Sim.wait(app, "composer.text")
        Sim.until(15, "Live composer") { composer.isHittable && composer.isEnabled }
        let draft = "Check the overview"
        composer.tap()
        app.typeText(draft)
        Sim.wait(app, "chat.title").tap()
        Sim.wait(app, "chat.tab.chat-ws-admin").tap()

        let pill = Sim.wait(app, "chat.steps")
        pill.tap()
        let step = Sim.wait(app, "chat.step.fixture-overview")
        let path = "admin/charts/overview.csv"
        XCTAssertTrue(step.label.contains("Read") && step.label.contains(path), step.label)
        step.tap()
        let output = Sim.wait(app, "chat.step.fixture-overview.output")
        XCTAssertTrue(output.label.contains("Overview series"), output.label)
        XCTAssertFalse(Sim.element(app, "sheet.changes").exists)
        let link = Sim.wait(app, "chat.step.changes.fixture-overview")
        XCTAssertTrue(link.label.contains(path), link.label)
        Sim.shot("iphone-step-file")
        link.tap()
        XCTAssertEqual(Sim.wait(app, "changes.step.path").label, path)
        Sim.wait(app, "changes.diff")
        Sim.wait(app, "changes.hunk.0")
        XCTAssertFalse(Sim.element(app, "changes.file.1").exists)
        XCTAssertFalse(Sim.element(app, "changes.commits").exists)
        Sim.shot("iphone-step-diff")
        Sim.wait(app, "changes.done").tap()
        Sim.until(15, "Back at the same step and unsent draft") {
            output.isHittable && step.value as? String == "Shown" && composer.value as? String == draft
        }
        step.tap()
        Sim.until(10, "The read collapses independently") { !output.exists && link.isHittable }
        pill.tap()
        Sim.until(10, "The tool group collapses independently") { !link.exists && !step.exists }
        Sim.wait(app, "chat.changes").tap()
        Sim.wait(app, "changes.file.1")
        XCTAssertFalse(Sim.element(app, "changes.diff").exists)
    }
}
