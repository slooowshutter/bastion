import XCTest

@MainActor
final class A3732CheckedTestAnswerTests: XCTestCase {
    func test_a3732_cancelNoteThenSendOneAnswerPerDisplayedTest() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture"])
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || chat.isHittable }
        (home.isHittable ? home : chat).tap()
        Sim.wait(app, "drawer.needsYou").tap()
        Sim.wait(app, "needsYou.filter.test").tap()
        let charts = "needsYou.test.fixture.ws-admin.charts"
        let light = "needsYou.test.fixture.ws-admin.light"
        let laps = "needsYou.test.fixture.ws-f1.laps"

        func reveal(_ id: String) -> XCUIElement {
            let item = Sim.element(app, id)
            for _ in 0..<5 where !item.isHittable { app.swipeUp() }
            XCTAssertTrue(item.isHittable && item.isEnabled, id)
            return item
        }
        reveal(charts + ".works").tap()
        Sim.until(15, "Works is acknowledged") { !Sim.element(app, charts).exists }
        reveal(light + ".doesNotWork").tap()
        Sim.wait(app, "needsYou.note.cancel").tap()
        Sim.until(10, "No answer after Cancel") {
            !Sim.element(app, "sheet.needsYouNote").exists && Sim.element(app, light).exists
        }
        reveal(light + ".doesNotWork").tap()
        let send = Sim.wait(app, "needsYou.note.send")
        XCTAssertFalse(send.isEnabled)
        let field = Sim.wait(app, "needsYou.note.field")
        field.tap()
        app.typeText("The labels are missing")
        Sim.until(10, "The original note is ready") { send.isEnabled }
        Sim.shot("needs-you-checked-note")
        send.tap()
        Sim.until(15, "The failure is acknowledged") {
            !Sim.element(app, "sheet.needsYouNote").exists && !Sim.element(app, light).exists
        }
        reveal(laps + ".later").tap()
        Sim.until(15, "Later is acknowledged") { !Sim.element(app, laps).exists }
    }
}
