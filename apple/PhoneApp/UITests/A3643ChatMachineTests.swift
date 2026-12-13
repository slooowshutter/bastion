import XCTest

@MainActor final class A3643ChatMachineTests: XCTestCase {
    func test_a3643_emptyChatNamesTheMacAndKeepsTheDraft() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture", "--setup-failed"])
        let home = Sim.element(app, "home.menu")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Dashboard or last chat") { home.isHittable || chat.isHittable }
        (home.isHittable ? home : chat).tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        let newChat = Sim.wait(app, "chat.compose")
        Sim.until(10, "New chat available") { newChat.isHittable && newChat.isEnabled }
        newChat.tap()
        let machine = Sim.wait(app, "chat.empty.machine")
        XCTAssertEqual(machine.label, "On Home Mac")
        Sim.shot("new-chat-machine")
        let composer = Sim.wait(app, "composer.text")
        composer.tap()
        let draft = "Ask about the index"
        app.typeText(draft)
        XCTAssertEqual(composer.value as? String, draft)
        let starter = app.buttons["Review the changes on this branch"].firstMatch
        Sim.until(10, "A starter cannot overwrite the draft") { !starter.exists || !starter.isEnabled }
    }
}
