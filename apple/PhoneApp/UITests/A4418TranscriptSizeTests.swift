import XCTest

@MainActor
final class A4418TranscriptSizeTests: XCTestCase {
    func test_a4418_largeReplayShowsNewestAndRespondsToChatSwitches() {
        continueAfterFailure = false
        let app = Sim.launch([
            "--fixture", "-phone.opensOnHome", "YES",
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"
        ])
        Sim.wait(app, "home.menu").tap()
        Sim.wait(app, "drawer.workspace.fixture.ws-tie").tap()
        let dock = Sim.wait(app, "approval.dock")
        let marker = Sim.wait(app, "approval.waiting")
        let allow = Sim.wait(app, "approval.allow")
        let deny = Sim.wait(app, "approval.deny")
        Sim.until(15, "The newest message and both choices are visible") {
            allow.isHittable && deny.isHittable && marker.isHittable
        }
        XCTAssertLessThanOrEqual(marker.frame.maxY, dock.frame.minY, "Waiting \(marker.frame) above dock \(dock.frame)")
        Sim.shot("approval-largest-text")
        Sim.wait(app, "chat.title").tap()
        Sim.wait(app, "chat.tab.tab-review").tap()
        Sim.until(15, "The other chat opens") { !dock.exists && !marker.exists }
        Sim.wait(app, "chat.title").tap()
        Sim.wait(app, "chat.tab.tab-rule").tap()
        Sim.until(15, "The command is still waiting for a decision") {
            marker.isHittable && allow.isHittable && deny.isHittable
        }
    }
}
