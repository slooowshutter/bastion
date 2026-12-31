import XCTest

extension A718SimTests {
    /// Exercise the current Dashboard and the paired host, including a new app process.
    func test_a4804_pairedChiefRequests() {
        let app = Sim.launch()
        Sim.wait(app, "screen.pairing", 30)
        Sim.mark("launched")
        Sim.tapAlert(["Open"], 15)
        Sim.label(app, "pairing.text", holds: "Pair with \(Sim.required("HOST_NAME")) at", 30)
        Sim.label(app, "pairing.text", holds: Sim.required("PAIR_CODE"), 5)
        Sim.wait(app, "pairing.pair").tap()
        Sim.label(app, "pairing.text", holds: "Click Allow on your Mac.", 30)
        Sim.mark("waiting")
        Sim.waitMark("allowed")
        Sim.wait(app, "screen.home", 30)
        Sim.tapAlert(["Allow"], 20)

        app.terminate()
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 10))
        app.launch()
        Sim.wait(app, "screen.home", 30)
        XCTAssertFalse(Sim.element(app, "screen.pairing").exists)
        Sim.wait(app, "home.menu").tap()
        Sim.wait(app, "drawer.chief").tap()
        let newThread = Sim.wait(app, "chief.newThread")
        Sim.until(30, "Chief is available on the paired Mac") { newThread.isEnabled && newThread.isHittable }
        newThread.tap()
        Sim.wait(app, "screen.chief-thread")
        let all = app.buttons["Show all steps"]
        XCTAssertTrue(all.waitForExistence(timeout: 20))
        all.tap()
        app.buttons["Show fewer steps"].tap()
        app.buttons["Requests"].tap()
        let empty = app.staticTexts["No requests in this conversation yet."]
        XCTAssertTrue(empty.waitForExistence(timeout: 20))
        app.buttons["Done"].tap()
        Sim.wait(app, "screen.chief-thread")
    }
}
