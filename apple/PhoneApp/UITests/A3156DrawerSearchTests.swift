import XCTest

@MainActor
final class A3156DrawerSearchTests: XCTestCase {
    func test_a3156_openLoadedIdeaAndBookmarkAndReturnToTheirLists() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture"])
        Sim.until(30, "the Dashboard or the last chat") {
            Sim.element(app, "screen.home").exists || Sim.element(app, "chat.menu").exists
        }
        Sim.wait(app, Sim.element(app, "screen.home").exists ? "home.menu" : "chat.menu").tap()
        let field = Sim.wait(app, "drawer.search")
        field.tap()
        field.typeText("weekly leagues")
        Sim.wait(app, "drawer.searchNote")
        let idea = Sim.wait(app, "drawer.idea.68c33936-b836-4ec9-b221-aeeeb8238287")
        XCTAssertTrue(idea.label.contains("Weekly leagues in FitFight"))
        Sim.shot("a3156-idea")
        idea.tap()
        Sim.wait(app, "screen.idea")
        Sim.wait(app, "back").tap()
        Sim.wait(app, "screen.ideas")
        Sim.wait(app, "ideas.menu").tap()

        Sim.wait(app, "drawer.clear").tap()
        Sim.until(10, "clearing search hides the loaded results") { !Sim.element(app, "drawer.searchNote").exists }
        field.tap()
        field.typeText("lenaortiz")
        let post = Sim.wait(app, "drawer.post.2124118306529101824")
        XCTAssertTrue(post.label.contains("Lena Ortiz on X"))
        Sim.shot("a3156-bookmark")
        post.tap()
        Sim.wait(app, "screen.xPost")
        Sim.wait(app, "back").tap()
        Sim.wait(app, "screen.ideas")
        Sim.wait(app, "ideas.folders")
    }
}
