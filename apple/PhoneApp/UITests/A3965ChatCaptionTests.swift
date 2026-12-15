import XCTest

@MainActor
final class A3965ChatCaptionTests: XCTestCase {
    func test_a3965_verifiedModelsInThePickerPreserveApprovalDraftAndReplyPreviews() {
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
        func tab(_ name: String) -> XCUIElement {
            app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "chat.tab.", name)).firstMatch
        }
        let current = tab("Recorded run")
        let helper = tab("Recorded helper")
        let caption = "Claude Code · Opus 5.5"
        Sim.until(15, "The selected and sibling chats name their configured model") {
            current.isSelected && !helper.isSelected && current.label.contains(caption) && helper.label.contains(caption)
        }
        let preview = "The activity chart is ready to review."
        XCTAssertFalse(helper.label.contains(preview))
        Sim.wait(app, "chats.previews").tap()
        Sim.until(15, "The requested reply and model appear together") {
            helper.label.contains(preview) && helper.label.contains(caption)
        }
        let sheet = Sim.wait(app, "sheet.chats")
        if !helper.isHittable { sheet.swipeUp() }
        Sim.shot("iphone-chat-models")
        helper.tap()
        Sim.until(15, "The recorded helper opens") { title.isHittable && title.label.contains("Recorded helper") }
        title.tap()
        Sim.until(15, "The same helper is selected") { helper.isSelected && helper.label.contains(caption) }
        if !current.isHittable { sheet.swipeUp() }
        current.tap()
        Sim.until(15, "Original draft and approval are untouched") {
            title.isHittable && title.label.contains("Recorded run") && composer.value as? String == draft && approval.isHittable
        }
    }
}
