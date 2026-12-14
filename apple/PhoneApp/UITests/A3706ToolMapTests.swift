import XCTest

@MainActor
final class A3706ToolMapTests: XCTestCase {
    func test_a3706_inspectOneReadAndTheKnownEmptyEditHistory() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-tool-map", "--fixture-before-request"])
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.exists || chat.exists }
        (home.exists ? home : chat).tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        let approval = Sim.wait(app, "approval.allow")
        let composer = Sim.wait(app, "composer.text")
        Sim.until(15, "Live composer") { composer.isEnabled && composer.isHittable }
        let draft = "Keep the tool map draft"
        composer.tap()
        app.typeText(draft)
        Sim.wait(app, "chat.title").tap()
        Sim.wait(app, "chats.calls").tap()
        Sim.wait(app, "calls.access").tap()
        XCTAssertTrue(Sim.wait(app, "access.summary").label.contains("2 of 2"))
        let read = Sim.wait(app, "access.row.0")
        XCTAssertTrue(read.label.contains("Read"))
        XCTAssertTrue((read.value as? String)?.contains("1 loaded call") == true)
        Sim.shot("access-map")
        if !read.isHittable { app.swipeUp() }
        read.tap()
        XCTAssertEqual(Sim.wait(app, "access.calls.title").label, "Read")
        XCTAssertFalse(Sim.element(app, "calls.row.1").exists)
        let call = Sim.wait(app, "calls.row.0")
        if !call.isHittable { app.swipeUp() }
        call.tap()
        XCTAssertTrue(Sim.wait(app, "calls.output").label.contains("First fixture line"))
        Sim.wait(app, "access.calls.back").tap()
        let edit = Sim.wait(app, "access.row.1")
        XCTAssertTrue(edit.label.contains("Edit"))
        XCTAssertEqual(edit.value as? String, "No loaded calls")
        if !edit.isHittable { app.swipeUp() }
        edit.tap()
        XCTAssertEqual(Sim.wait(app, "access.calls.title").label, "Edit")
        Sim.wait(app, "calls.empty")
        XCTAssertFalse(call.exists)
        Sim.wait(app, "access.calls.back").tap()
        Sim.wait(app, "access.back").tap()
        Sim.wait(app, "calls.row.1")
        Sim.wait(app, "calls.done").tap()
        let same = Sim.wait(app, "chat.tab.tab-rule")
        XCTAssertTrue(same.isSelected)
        same.tap()
        Sim.until(15, "The same draft and unanswered approval remain") {
            composer.value as? String == draft && approval.isHittable
        }
    }
}
