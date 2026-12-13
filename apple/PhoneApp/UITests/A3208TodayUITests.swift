import XCTest

@MainActor
final class A3208TodayUITests: XCTestCase {
    func test_a3208_dailyReportUsesTurnTimeAndKeepsUnknownCost() {
        continueAfterFailure = false
        let app = Sim.launch(["--fixture"])
        let home = Sim.element(app, "screen.home")
        Sim.until(30, "Dashboard or last chat") { home.exists || Sim.element(app, "chat.menu").exists }
        if !home.exists {
            Sim.wait(app, "chat.menu").tap()
            Sim.wait(app, "drawer.dashboard").tap()
        }
        let refresh = Sim.wait(app, "home.today.refresh")
        for _ in 0..<6 where !refresh.isHittable { app.swipeUp() }
        let mac = Sim.wait(app, "home.today.mac.fixture")
        let time = Sim.wait(app, "home.today.time")
        let spend = Sim.wait(app, "home.today.spend")
        func matchesFixture() -> Bool {
            mac.label.contains("Home Mac") && time.label.contains("48s")
                && time.label.filter(\.isNumber).hasSuffix("2752")
                && spend.label.contains("Not reported") && !spend.label.contains("$0")
        }
        Sim.until(10, "One turn with no reported cost") { matchesFixture() }
        Sim.shot("dashboard-today")
        refresh.tap()
        Sim.until(10, "Refreshing preserves one turn") { time.exists && spend.exists && matchesFixture() }
    }
}
