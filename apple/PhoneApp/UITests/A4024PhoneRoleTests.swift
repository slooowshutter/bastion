import XCTest

@MainActor
final class A4024PhoneRoleTests: XCTestCase {
    func test_a4024_machinesDescribesThePhoneWithoutAskingForSharing() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture"])
        let home = Sim.element(app, "home.menu")
        let menu = Sim.element(app, "chat.menu")
        Sim.until(30, "Home or last chat") { home.isHittable || menu.isHittable }
        (home.isHittable ? home : menu).tap()
        Sim.wait(app, "drawer.machines").tap()
        let row = Sim.wait(app, "machines.thisPhone")
        for _ in 0..<4 where !row.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(row.isHittable)
        XCTAssertTrue(row.label.contains("This iPhone, screen only. Work runs on your Macs."))
        XCTAssertFalse(Sim.element(app, "phoneBridge.masterToggle").exists)
        Sim.shot("machines-work-location")
        Sim.wait(app, "machines.done").tap()
    }
}
