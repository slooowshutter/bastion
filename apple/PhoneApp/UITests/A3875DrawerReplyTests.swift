import XCTest

@MainActor
final class A3875DrawerReplyTests: XCTestCase {
    func test_a3875_checkAndHideOneRecordedReplyInTheDrawerAndProjectPanel() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-agent-turns", "--fixture-review-approval", "--fixture-chat-previews"])
        let home = Sim.element(app, "home.menu")
        let menu = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || menu.isHittable }
        (home.isHittable ? home : menu).tap()
        let workspace = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "drawer.workspace.fixture.", "Review activity")).firstMatch
        Sim.until(20, "Workspace with a recorded helper") { workspace.exists }
        workspace.tap()
        let approval = Sim.wait(app, "approval.allow")
        let composer = Sim.wait(app, "composer.text")
        let draft = "Keep the changes here"
        composer.tap()
        app.typeText(draft)
        menu.tap()
        let control = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "drawer.reply.", "Recorded helper")).firstMatch
        let line = Sim.element(app, "drawer.reply.line")
        func check() {
            Sim.until(15, "Preview available") { control.exists }
            for _ in 0..<4 where !control.isHittable { app.swipeUp() }
            XCTAssertFalse(line.exists)
            control.tap()
            let text = Sim.wait(app, "drawer.reply.line")
            XCTAssertTrue(text.label.contains("The activity chart is ready to review."), text.label)
        }
        check()
        Sim.shot("drawer-recorded-reply")
        control.tap()
        Sim.until(10, "Manually hidden") { !line.exists }
        check()
        Sim.wait(app, "drawer.rail").tap()
        let badge = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label BEGINSWITH %@", "rail.project.fixture.", "bastion,")).firstMatch
        Sim.until(15, "Project rail") { badge.isHittable && !line.exists }
        badge.tap()
        Sim.wait(app, "rail.title")
        check()
        Sim.shot("project-recorded-reply")
        Sim.wait(app, "drawer.search").tap()
        Sim.until(10, "Search dismisses the preview") { !line.exists && !control.exists }
        Sim.wait(app, "rail.all").tap()
        Sim.wait(app, "drawer.dashboard")
        XCTAssertFalse(line.exists)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: 0.28)).tap()
        Sim.until(15, "Same chat and draft") { menu.isHittable && composer.isHittable }
        XCTAssertEqual(composer.value as? String, draft)
        XCTAssertTrue(approval.exists)
    }
}
