import XCTest

@MainActor
final class A3169ApprovalDockTests: XCTestCase {
    func test_a3169_keyboardAndSwitchingChatsKeepTheRightCommandAccessible() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture"])
        Sim.until(30, "Dashboard or last chat") {
            Sim.element(app, "home.menu").exists || Sim.element(app, "chat.menu").exists
        }
        Sim.wait(app, Sim.element(app, "home.menu").exists ? "home.menu" : "chat.menu").tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        Sim.wait(app, "approval.dock")
        let allow = Sim.wait(app, "approval.allow")
        let deny = Sim.wait(app, "approval.deny")
        let composer = Sim.wait(app, "composer.text")
        Sim.shot("approval-dock")
        composer.tap()
        let keyboard = app.keyboards.firstMatch
        Sim.until(15, "approval actions above the keyboard") {
            keyboard.exists && allow.isHittable && deny.isHittable && allow.frame.maxY <= keyboard.frame.minY
        }
        Sim.shot("approval-keyboard")
        Sim.wait(app, "chat.title").tap()
        let tabs = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'chat.tab.'"))
        Sim.until(15, "chat tabs") { tabs.count >= 2 }
        let rows = tabs.allElementsBoundByIndex
        guard let current = rows.first(where: { $0.isSelected }),
            let other = rows.first(where: { !$0.isSelected })
        else { return XCTFail("Expected a selected chat and another chat") }
        let first = current.identifier
        other.tap()
        Sim.until(15, "approval hidden on the other chat") { !Sim.element(app, "approval.dock").exists }
        Sim.wait(app, "chat.title").tap()
        Sim.wait(app, first).tap()
        Sim.until(15, "approval comes back") { allow.isHittable }
        allow.tap()
        Sim.until(15, "host resolution removes approval") {
            !Sim.element(app, "approval.dock").exists && !Sim.element(app, "approval.allow").exists
        }
    }
}
