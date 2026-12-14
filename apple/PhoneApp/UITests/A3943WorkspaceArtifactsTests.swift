import XCTest

@MainActor
final class A3943WorkspaceArtifactsTests: XCTestCase {
    func test_a3943_aPageOpensOnlyOnSelectionAndLeavesTheDraftAndApprovalAlone() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-agent-turns", "--fixture-review-approval", "--fixture-workspace-artifacts"])
        let home = Sim.element(app, "home.menu")
        let menu = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || menu.isHittable }
        (home.isHittable ? home : menu).tap()
        let row = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "drawer.workspace.fixture.", "Review activity")).firstMatch
        Sim.until(20, "Workspace with a pending approval") { row.exists }
        row.tap()
        let approval = Sim.wait(app, "approval.allow")
        let composer = Sim.wait(app, "composer.text")
        let draft = "Keep this draft"
        composer.tap()
        app.typeText(draft)
        let title = Sim.wait(app, "chat.title")
        let original = title.label
        title.tap()
        let button = Sim.wait(app, "chats.artifacts")
        XCTAssertEqual(button.label, "Workspace artifacts")
        button.tap()
        Sim.wait(app, "artifacts.incomplete")
        let first = Sim.wait(app, "artifacts.page.0")
        XCTAssertEqual(first.label, "current.html")
        XCTAssertEqual(Sim.wait(app, "artifacts.page.1").label, "prior.html")
        let image = Sim.element(app, "artifacts.image")
        XCTAssertFalse(image.exists)
        Sim.shot("iphone-workspace-artifacts")
        Sim.wait(app, "artifacts.retry").tap()
        Sim.until(15, "Checked the list again") {
            first.isHittable && !Sim.element(app, "artifacts.incomplete").exists
        }
        first.tap()
        Sim.wait(app, "artifacts.image")
        Sim.shot("iphone-artifact-preview")
        Sim.wait(app, "artifacts.source").tap()
        let source = Sim.wait(app, "artifacts.html")
        XCTAssertTrue(source.label.contains("Current walk"), source.label)
        Sim.wait(app, "artifacts.back").tap()
        Sim.wait(app, "artifacts.page.1").tap()
        Sim.wait(app, "artifacts.image")
        XCTAssertFalse(source.exists)
        Sim.wait(app, "artifacts.source").tap()
        XCTAssertTrue(Sim.wait(app, "artifacts.html").label.contains("Previous walk"))
        Sim.wait(app, "artifacts.close").tap()
        Sim.until(15, "Returned to the chat title sheet") { button.isHittable && !source.exists }
        button.tap()
        Sim.wait(app, "artifacts.page.0")
        XCTAssertFalse(image.exists || source.exists)
        Sim.wait(app, "artifacts.close").tap()
        Sim.until(15, "Fresh visit is closed") { button.isHittable }
        Sim.wait(app, "sheet.chats").swipeDown()
        Sim.until(15, "Back at the same chat and draft") {
            composer.isHittable && composer.value as? String == draft && title.label == original && approval.exists
        }
    }
}
