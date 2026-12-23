import XCTest

@MainActor
final class A4608MemorySearchTests: XCTestCase {
    func test_a4608_searchByOwnerAndRestoreTheFullList() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--fixture-owner-memory"])
        Sim.until(30, "Home or a chat") {
            Sim.element(app, "home.memory").exists || Sim.element(app, "chat.menu").exists
        }
        if !Sim.element(app, "home.memory").exists {
            Sim.wait(app, "chat.menu").tap()
            Sim.wait(app, "drawer.dashboard").tap()
        }
        Sim.wait(app, "home.memory").tap()
        Sim.wait(app, "memory.empty")
        Sim.wait(app, "memory.remember").tap()
        let words = Sim.wait(app, "memory.words")
        words.tap()
        words.typeText("Fixture menu")
        Sim.wait(app, "memory.save").tap()
        Sim.wait(app, "memory.learned")
        Sim.wait(app, "memory.machineName")
        app.navigationBars.buttons.firstMatch.tap()
        Sim.wait(app, "memory.group.Rules")

        func search(_ term: String) {
            let button = Sim.element(app, "memory.openSearch")
            if button.exists { button.tap() }
            let field = Sim.wait(app, "memory.search")
            field.tap()
            field.typeText(term)
        }
        search("missing")
        Sim.wait(app, "memory.showAll").tap()
        Sim.wait(app, "memory.group.Rules")
        search("You said it")
        Sim.until(10, "the saved note matches its owner source") {
            Sim.element(app, "memory.group.Rules").exists && !Sim.element(app, "memory.showAll").exists
        }
        Sim.wait(app, "memory.clear").tap()
        Sim.wait(app, "memory.group.Rules")
    }
}
