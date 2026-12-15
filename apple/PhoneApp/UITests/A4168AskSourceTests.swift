import XCTest

@MainActor
final class A4168AskSourceTests: XCTestCase {
    func test_a4168_readBothSourceKindsThenOpenOnlyTheBuildChat() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-ask-chat", "--fixture-ask-source"])
        let home = Sim.element(app, "home.menu")
        let menu = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || menu.isHittable }
        (home.isHittable ? home : menu).tap()
        Sim.wait(app, "drawer.ideas").tap()
        Sim.wait(app, "ideas.page.asks").tap()
        let post = "9f1d2c3b-4a5e-4f60-8a7b-1c2d3e4f5a01"
        let idea = "9f1d2c3b-4a5e-4f60-8a7b-1c2d3e4f5a03"
        func reveal(_ id: String) -> XCUIElement {
            let item = Sim.wait(app, id)
            for _ in 0..<4 where !item.isHittable {
                if item.frame.midY < app.frame.midY { app.swipeDown(velocity: .slow) }
                else { app.swipeUp(velocity: .slow) }
            }
            XCTAssertTrue(item.isHittable)
            return item
        }
        reveal("ask.source." + post).tap()
        Sim.wait(app, "ask.source.sheet")
        XCTAssertTrue(app.staticTexts["X bookmark"].exists)
        XCTAssertTrue(app.staticTexts["Your build note"].exists)
        Sim.wait(app, "ask.source.back").tap()
        reveal("ask.source." + idea).tap()
        Sim.wait(app, "ask.source.sheet")
        XCTAssertTrue(app.staticTexts["Weekly leagues in FitFight"].exists)
        XCTAssertFalse(menu.isHittable)
        Sim.wait(app, "ask.source.back").tap()
        let started = reveal("ask." + idea)
        XCTAssertTrue(started.label.contains("Home Mac"))
        started.tap()
        Sim.wait(app, "chat.title").tap()
        let build = Sim.wait(app, "chat.tab.tab-badge")
        Sim.until(10, "Build chat selected") { build.isSelected }
    }
}
