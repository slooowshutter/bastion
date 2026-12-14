import XCTest

@MainActor
final class A3955SavedArtifactsTests: XCTestCase {
    func test_a3955_saveAViewedPageAndRemoveOnlyTheSelectedArchivedCopy() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-agent-turns", "--fixture-review-approval", "--fixture-workspace-artifacts"])
        let home = Sim.element(app, "home.menu")
        let menu = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || menu.isHittable }
        (home.isHittable ? home : menu).tap()
        let row = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "drawer.workspace.fixture.", "Review activity")).firstMatch
        Sim.until(20, "Workspace with a pending approval") { row.isHittable }
        row.tap()
        let approval = Sim.wait(app, "approval.allow")
        let composer = Sim.wait(app, "composer.text")
        let draft = "Keep the walk notes"
        composer.tap()
        app.typeText(draft)
        let title = Sim.wait(app, "chat.title")
        let original = title.label
        title.tap()
        let opener = Sim.wait(app, "chats.artifacts")
        opener.tap()
        Sim.wait(app, "artifacts.page.0").tap()
        let image = Sim.wait(app, "artifacts.image")
        XCTAssertFalse(Sim.element(app, "artifacts.saved").exists)
        Sim.wait(app, "artifacts.save").tap()
        Sim.wait(app, "artifacts.saved")
        Sim.wait(app, "artifacts.close").tap()
        Sim.until(15, "Back at the title sheet") { opener.isHittable }
        opener.tap()
        Sim.wait(app, "artifacts.library").tap()
        func saved(_ name: String) -> XCUIElement {
            app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@",
                                             "artifacts.saved.page.", name)).firstMatch
        }
        let current = saved("current.html")
        let prior = saved("prior.html")
        Sim.until(15, "Saved pages from this Mac") { current.isHittable && prior.isHittable }
        XCTAssertFalse(image.exists)
        XCTAssertTrue(prior.label.contains("Trail notes") && prior.label.contains("Archived"), prior.label)
        Sim.shot("iphone-saved-pages")
        prior.tap()
        Sim.wait(app, "artifacts.image")
        Sim.wait(app, "artifacts.source").tap()
        XCTAssertTrue(Sim.wait(app, "artifacts.html").label.contains("Previous walk"))
        Sim.wait(app, "artifacts.saved").tap()
        Sim.wait(app, "artifacts.remove.cancel").tap()
        Sim.wait(app, "artifacts.back").tap()
        Sim.until(15, "Cancellation kept both copies") { current.isHittable && prior.isHittable }
        prior.tap()
        Sim.wait(app, "artifacts.image")
        Sim.wait(app, "artifacts.saved").tap()
        Sim.wait(app, "artifacts.remove.confirm").tap()
        Sim.until(15, "Only the selected archived copy was removed") { current.isHittable && !prior.exists }
        Sim.wait(app, "artifacts.saved.refresh").tap()
        Sim.until(15, "The remaining copy is still available") { current.isHittable && !prior.exists }
        current.tap()
        Sim.wait(app, "artifacts.image")
        Sim.wait(app, "artifacts.source").tap()
        XCTAssertTrue(Sim.wait(app, "artifacts.html").label.contains("Current walk"))
        Sim.wait(app, "artifacts.close").tap()
        Sim.until(15, "Returned to the chat title sheet") { opener.isHittable }
        Sim.wait(app, "sheet.chats").swipeDown()
        Sim.until(15, "The draft and approval are untouched") {
            composer.isHittable && composer.value as? String == draft && title.label == original && approval.exists
        }
    }
}
