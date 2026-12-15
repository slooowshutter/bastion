import XCTest

@MainActor
final class A3682HomeBalanceTests: XCTestCase {
    func test_a3682_weekReportsUsedAndRemainingWithoutLeavingHome() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture"])
        let home = Sim.element(app, "screen.home")
        let chat = Sim.element(app, "chat.menu")
        Sim.until(30, "Home or last chat") { home.exists || chat.exists }
        if !home.exists {
            chat.tap()
            Sim.wait(app, "drawer.dashboard").tap()
        }
        let week = Sim.wait(app, "home.usage.weekly_all")
        for _ in 0..<5 where !week.isHittable { app.swipeUp() }
        week.tap()
        let meter = Sim.wait(app, "home.usage.window")
        Sim.until(10, "The weekly reading includes its remaining balance and reset") {
            meter.label.contains("38% used") && meter.label.contains("62% left") && meter.label.contains("Resets")
        }
        Sim.shot("home-balance")
        Sim.wait(app, "home.usage.settings").tap()
        Sim.wait(app, "settings.done").tap()
        Sim.wait(app, "screen.home")
    }
}
