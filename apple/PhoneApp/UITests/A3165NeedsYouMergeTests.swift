import XCTest

@MainActor
final class A3165NeedsYouMergeTests: XCTestCase {
    func test_a3165_mergeOpensTheShipSheetWithoutMerging() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture"])
        Sim.until(30, "Dashboard or last chat") {
            Sim.element(app, "home.menu").exists || Sim.element(app, "chat.menu").exists
        }
        if !Sim.element(app, "home.menu").exists {
            Sim.wait(app, "chat.menu").tap()
            Sim.wait(app, "drawer.dashboard").tap()
        }
        Sim.wait(app, "home.needsYou", 15).tap()
        Sim.wait(app, "screen.needsYou")
        let merge = Sim.wait(app, "needsYou.merge.fixture.ws-glossary")
        for _ in 0..<4 where !merge.isHittable { app.swipeUp() }
        XCTAssertTrue(merge.isHittable)
        Sim.shot("needs-merge")
        merge.tap()
        Sim.until(15, "Ship is on glossary") { Sim.element(app, "ship.title").label.contains("#205") }
        Sim.shot("needs-merge-sheet")
        Sim.wait(app, "ship.close").tap()
        Sim.wait(app, "needsYou.merge.fixture.ws-glossary")
    }
}
