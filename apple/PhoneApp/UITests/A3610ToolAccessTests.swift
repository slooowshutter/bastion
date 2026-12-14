import XCTest

@MainActor
final class A3610ToolAccessTests: XCTestCase {
    func test_a3610_checkAnIncompleteProfileWithoutChangingTheHistoryApprovalOrDraft() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-tool-access"])
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.exists || chat.exists }
        (home.exists ? home : chat).tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        let approval = Sim.wait(app, "approval.allow")
        let composer = Sim.wait(app, "composer.text")
        Sim.until(15, "Live composer") { composer.isEnabled && composer.isHittable }
        let draft = "Check tool access"
        composer.tap()
        app.typeText(draft)
        Sim.wait(app, "chat.title").tap()
        Sim.wait(app, "chats.calls").tap()
        let check = Sim.wait(app, "calls.access")
        XCTAssertFalse(Sim.element(app, "access.summary").exists)
        Sim.wait(app, "calls.row.0").tap()
        let output = Sim.wait(app, "calls.output")
        let original = output.label
        check.tap()
        let summary = Sim.wait(app, "access.summary")
        XCTAssertTrue(summary.label.contains("1 of 2") && summary.label.contains("Built-in tools") && summary.label.contains("incomplete"), summary.label)
        let off = Sim.wait(app, "access.row.0")
        XCTAssertTrue(off.label.contains("Edit") && off.label.contains("Off") && off.label.contains("next prompt"), off.label)
        let ask = Sim.wait(app, "access.row.1")
        XCTAssertTrue(ask.label.contains("Bastion") && ask.label.contains("Asks before use"), ask.label)
        XCTAssertFalse(output.exists)
        Sim.shot("chat-tool-access")
        Sim.wait(app, "access.refresh").tap()
        Sim.until(10, "The explicit refresh returned the same reported profile") { summary.exists && off.exists && ask.exists }
        Sim.wait(app, "access.back").tap()
        Sim.until(10, "The same recorded result is open again") { output.exists && output.label == original }
        Sim.wait(app, "calls.done").tap()
        let same = Sim.wait(app, "chat.tab.tab-rule")
        XCTAssertTrue(same.isSelected)
        same.tap()
        Sim.until(15, "The same draft and unanswered approval remain") {
            composer.value as? String == draft && approval.isHittable
        }
    }
}
