import XCTest

@MainActor
final class A3961ArchivedArtifactsTests: XCTestCase {
    func test_a3961_chooseAnArchiveSaveAnUnsavedPageAndReturnToTheLiveWorkspace() {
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
        let draft = "Keep the archive notes"
        composer.tap()
        app.typeText(draft)
        let title = Sim.wait(app, "chat.title")
        let original = title.label
        title.tap()
        let opener = Sim.wait(app, "chats.artifacts")
        opener.tap()
        let first = Sim.wait(app, "artifacts.page.0")
        XCTAssertEqual(first.label, "current.html")
        Sim.wait(app, "artifacts.archived").tap()
        let archive = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "artifacts.archive.", "Trail notes")).firstMatch
        Sim.until(15, "Archive identified by workspace and project") {
            archive.isHittable && archive.label.contains("bastion") && archive.label.contains("Archived")
        }
        let image = Sim.element(app, "artifacts.image")
        XCTAssertFalse(first.exists || image.exists)
        archive.tap()
        Sim.until(15, "The selected archive lists its own pages") { first.isHittable && first.label == "overlook.html" }
        let prior = Sim.wait(app, "artifacts.page.1")
        XCTAssertEqual(prior.label, "prior.html")
        XCTAssertFalse(image.exists || Sim.element(app, "artifacts.html").exists)
        Sim.shot("iphone-archive-pages")
        first.tap()
        Sim.wait(app, "artifacts.image")
        XCTAssertFalse(Sim.element(app, "artifacts.saved").exists)
        Sim.wait(app, "artifacts.save").tap()
        Sim.wait(app, "artifacts.saved")
        Sim.shot("iphone-archive-saved")

        func checkSource(_ text: String) {
            Sim.wait(app, "artifacts.image")
            Sim.wait(app, "artifacts.source").tap()
            let source = Sim.wait(app, "artifacts.html")
            XCTAssertTrue(source.label.contains(text), source.label)
        }

        checkSource("Archived overlook")
        Sim.wait(app, "artifacts.back").tap()
        Sim.wait(app, "artifacts.page.1").tap()
        checkSource("Revised walk")
        Sim.wait(app, "artifacts.back").tap()
        Sim.wait(app, "artifacts.archives").tap()
        Sim.until(15, "The workspace is still in Archived") { archive.isHittable && !first.exists }
        Sim.wait(app, "artifacts.workspace").tap()
        Sim.until(15, "The live list is back") { first.isHittable && first.label == "current.html" }
        Sim.wait(app, "artifacts.library").tap()

        func copy(_ name: String) -> XCUIElement {
            app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@",
                                             "artifacts.saved.page.", name)).firstMatch
        }
        let saved = copy("overlook.html")
        let originalCopy = copy("prior.html")
        Sim.until(15, "Both archived copies are in Saved") { saved.isHittable && originalCopy.isHittable }
        XCTAssertTrue(saved.label.contains("Trail notes") && saved.label.contains("Archived"), saved.label)
        saved.tap()
        checkSource("Archived overlook")
        Sim.wait(app, "artifacts.back").tap()
        Sim.until(15, "The original saved copy is available") { originalCopy.isHittable }
        originalCopy.tap()
        checkSource("Previous walk")
        Sim.wait(app, "artifacts.close").tap()
        Sim.until(15, "Returned to the chat title sheet") { opener.isHittable }
        Sim.wait(app, "sheet.chats").swipeDown()
        Sim.until(15, "The draft and approval are untouched") {
            composer.isHittable && composer.value as? String == draft && title.label == original && approval.isHittable
        }
    }
}
