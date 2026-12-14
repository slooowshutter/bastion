import XCTest

@MainActor
final class A3982BuildReceiptTests: XCTestCase {
    private func start(_ item: String, build: String) -> XCUIApplication {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-build-receipt"])
        let home = Sim.element(app, "home.menu")
        let menu = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || menu.isHittable }
        (home.isHittable ? home : menu).tap()
        Sim.wait(app, "drawer.ideas").tap()
        Sim.wait(app, item.hasPrefix("idea.") ? "ideas.filter.ideas" : "ideas.filter.x").tap()
        let row = Sim.wait(app, item)
        for _ in 0..<4 where !row.isHittable { app.swipeUp(velocity: .slow) }
        row.tap()
        let button = Sim.wait(app, build)
        button.tap()
        Sim.wait(app, "build.start").tap()
        Sim.wait(app, "build.started.chat")
        XCTAssertTrue(button.exists && Sim.element(app, "build.started.asks").exists)
        XCTAssertFalse(menu.isHittable)
        return app
    }

    func test_a3982_openRecordedChatOnlyByTappingTheReceipt() {
        let app = start("idea.68c33936-b836-4ec9-b221-aeeeb8238287", build: "idea.build")
        Sim.shot("build-idea-open-chat")
        Sim.element(app, "build.started.chat").tap()
        Sim.wait(app, "chat.title").tap()
        let recorded = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "chat.tab.", "Recorded build")).firstMatch
        Sim.until(15, "The recorded chat is selected") { recorded.isSelected }
        Sim.shot("build-idea-selected-chat")
    }

    func test_a3982_bookmarkKeepsAnIndependentAsksLink() {
        let app = start("post.2124118306529101824", build: "xPost.build")
        Sim.element(app, "build.started.asks").tap()
        Sim.wait(app, "ideas.asks")
        let newest = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'ask.'")).firstMatch
        Sim.until(15, "This post's ask") { newest.exists && newest.label.contains("@lenaortiz_dev") }
        XCTAssertFalse(Sim.element(app, "chat.menu").isHittable)
    }
}
