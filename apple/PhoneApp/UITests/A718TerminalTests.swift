import XCTest

/// A terminal of `p7_host` on the phone (16.1 row 9). The script opens the
/// terminal (`bastion term open`) and reads the host's side: what the phone
/// types shows in `term read`, and `term list` shows no size change after
/// typing, a pinch or a double tap, and the phone's size after "Fit to this
/// phone".
extension A718SimTests {
    func test_a718_simTerminal() {
        let workspace = Sim.required("WORKSPACE_ID")
        let terminal = Sim.required("TERMINAL_ID")
        let app = Sim.launch()
        Sim.wait(app, "screen.workspaces", 30)
        Self.openChat(app, "workspace.\(Self.recordID(app, workspace)).\(workspace)")
        Sim.wait(app, "open-terminal").tap()
        Sim.wait(app, "screen.terminal", 20)
        let tab = Sim.wait(app, "terminal.tab.\(terminal)", 20, "(the tab of the terminal that the script opened)")
        if !tab.isSelected { tab.tap() }
        let view = Sim.wait(app, "terminal.view", 20)
        Sim.until(20, "the terminal still catches up") { !Sim.element(app, "catching-up").exists }

        // A pinch and a double tap only scale the drawing.
        view.pinch(withScale: 2.0, velocity: 1.0)
        view.doubleTap()
        Sim.mark("gestures")
        Sim.waitMark("unchanged", 60)

        // "Fit to this phone": the one size that the phone sends, worked out
        // here again from the frame of the view; the script compares the host's.
        let start = Sim.terminalSize(view)
        let expected = Sim.expectedFit(view, app)
        Sim.wait(app, "terminal.fit").tap()
        Sim.until(20, "Fit to this phone did not change the size that the phone shows") {
            Sim.terminalSize(view).map { $0 != start } ?? false
        }
        XCTAssertTrue(
            Sim.isFit(Sim.terminalSize(view), expected),
            "after Fit the phone shows \(Sim.terminalSize(view) ?? "no size"), not the fit of its view \(expected)")
        Sim.mark("fit", Sim.terminalSize(view) ?? "")
        Sim.waitMark("sized", 60)

        // Typed keys reach the shell; the keyboard does not change the size.
        // While the keyboard is up the caret blinks and XCTest sees no idle
        // app: the keyboard goes down right after.
        Sim.withoutIdleWaits(app) {
            view.tap()
            Sim.until(10, "no keyboard") { app.keyboards.firstMatch.exists }
            app.typeText("echo hi\n")
            Sim.shot("terminal")
            Sim.wait(app, "key.keyboard").tap()
        }
        Sim.mark("typed")
        Sim.waitMark("checked", 60)
    }
}
