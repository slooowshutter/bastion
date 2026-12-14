import XCTest

@MainActor
final class A3969WorkspaceFactsTests: XCTestCase {
    func test_a3969_disclosureLeavesTheDraftSelectionApprovalAndPreviewsAlone() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-agent-turns", "--fixture-review-approval", "--fixture-chat-previews"])
        let home = Sim.element(app, "home.menu")
        let menu = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || menu.isHittable }
        (home.isHittable ? home : menu).tap()
        let row = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "drawer.workspace.fixture.", "Review activity")).firstMatch
        Sim.until(20, "Workspace with a recorded helper") { row.isHittable }
        row.tap()
        let approval = Sim.wait(app, "approval.allow")
        let composer = Sim.wait(app, "composer.text")
        let draft = "Keep the review notes"
        composer.tap()
        app.typeText(draft)
        let title = Sim.wait(app, "chat.title")
        title.tap()
        let details = Sim.wait(app, "chats.details")
        let project = Sim.element(app, "chats.details.project")
        XCTAssertFalse(project.exists)
        details.tap()
        Sim.until(15, "The selected project") { project.exists && project.label.contains("bastion") }
        for field in ["created", "activity"] {
            let line = Sim.wait(app, "chats.details." + field)
            XCTAssertFalse(line.label.contains("Not reported"))
        }
        for field in ["stage", "waits", "changes", "next"] {
            XCTAssertFalse(Sim.element(app, "chats.details." + field).exists)
        }
        Sim.shot("iphone-workspace-details")
        details.tap()
        Sim.until(15, "Details close") { !project.exists }
        let current = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "chat.tab.", "Recorded run")).firstMatch
        XCTAssertTrue(current.isSelected && current.label.contains("Claude Code · Opus 5.5"))
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "The activity chart is ready to review.")).firstMatch.exists)
        Sim.wait(app, "sheet.chats").swipeDown()
        Sim.until(15, "Same chat with original draft and approval") {
            title.isHittable && title.label.contains("Recorded run") && composer.value as? String == draft && approval.isHittable
        }
    }
}
