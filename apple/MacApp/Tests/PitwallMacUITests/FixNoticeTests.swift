import AppKit
import Foundation
import PitwallKit
import Testing

@testable import PitwallMacUI

// Fix wave "mac", item 1 (25 Nov 2026). A terminal that ⌘T or "+" could not
// open, and every notice of the app, reached only the log: the owner saw
// nothing. Now they show as the toast of a problem at the foot of the window.

/// Box opens no terminal.
private let refuseTerminals: @Sendable (PWCommand) -> PWCommandResult.OneOf_Result? = { command in
    if case .openTerminal = command.body { return a35Error(.failedPrecondition, "no shell on this machine") }
    return nil
}

@MainActor
private func shownToast(_ dock: DockAppHost) -> PaletteToastView? {
    dock.controller.root.subviews.compactMap { $0 as? PaletteToastView }.last
}

@MainActor @Test func fix_newTerminalThatTheHostRefusesShowsAProblemToast() async throws {
    try await withFixApp(answer: refuseTerminals) { app, dock in
        // ⌘T with one machine and no workspace: a terminal there.
        app.addTab()
        try await a35Until("the toast of the refusal") { shownToast(dock)?.text == "Box did not open a terminal: no shell on this machine" }
        #expect(shownToast(dock)?.isProblem == true)
        #expect(app.lastNotice == "Box did not open a terminal: no shell on this machine")
    }
}

@MainActor @Test func fix_plusOnAMachineThatIsGoneShowsAProblemToast() async throws {
    try await withFixApp { app, dock in
        let plus = try #require(dock.plusSource)
        plus.newTerminal("rec-gone")
        try await a35Until("the toast of the machine that is gone") { shownToast(dock)?.text.contains("did not open a terminal") == true }
        let text = try #require(shownToast(dock)?.text)
        #expect(text == "The machine did not open a terminal: it is not one of the machines of this app", "\(text)")
        #expect(shownToast(dock)?.isProblem == true)
    }
}

@MainActor @Test func fix_aProblemToastHasTheAlertSignAndStaysLonger() throws {
    let dock = dockHost()
    dock.controller.palette.say("Home Mac did not open a terminal: no such folder", isProblem: true)
    let toast = try #require(shownToast(dock))
    #expect(toast.isProblem && toast.text == "Home Mac did not open a terminal: no such folder")
    #expect(Theme.Bar.problemTime > Theme.Bar.toastTime)
    dock.controller.palette.say("Theme: Line under tabs, Off")
    let confirmation = try #require(shownToast(dock))
    #expect(!confirmation.isProblem && dock.controller.palette.shownToast == "Theme: Line under tabs, Off")

    // On the sample window, for the review: the toast of a problem at the foot, over the status bar.
    let window = try Fixture.dockWindow(style: StyleModel(defaults: MemoryDefaults()))
    let root = window.root
    root.setFrameSize(Theme.Metric.referenceSize)
    root.layoutSubtreeIfNeeded()
    window.palette.say("Home Mac did not open a terminal: no such folder /Users/marc/code/fitfight", isProblem: true)
    let placed = try #require(root.subviews.compactMap { $0 as? PaletteToastView }.last)
    #expect(placed.frame.width > 0 && root.bounds.contains(placed.frame.insetBy(dx: Theme.Bar.shadowRoom, dy: Theme.Bar.shadowRoom)))
    try shoot(root, size: root.bounds.size, as: "fix-problem-toast.png")
}

// From the check of the "mac" work: a problem is said to VoiceOver at once, and a long one wraps to at most three
// lines instead of being cut at one; a confirmation stays one line.
@MainActor @Test func dyn_aProblemIsAnnouncedAndALongOneWraps() throws {
    let window = try Fixture.dockWindow(style: StyleModel(defaults: MemoryDefaults()))
    let root = window.root
    root.setFrameSize(Theme.Metric.referenceSize)
    root.layoutSubtreeIfNeeded()
    var said: [String] = []
    window.palette.announce = { text, _ in said.append(text) }
    window.palette.say("Theme: Line under tabs, Off")
    let confirmation = try #require(root.subviews.compactMap { $0 as? PaletteToastView }.last)
    let oneLine = confirmation.frame.height
    #expect(said.isEmpty, "a confirmation is not announced")

    let long = "Home Mac did not open a terminal: the folder /Users/marc/code/fitfight/packages/standings-service is not there any more, "
        + "and the workspace that held it was archived on Work Mac. Open the workspace again, then try once more."
    window.palette.say(long, isProblem: true)
    #expect(said == [long])
    let problem = try #require(root.subviews.compactMap { $0 as? PaletteToastView }.last)
    #expect(problem.frame.height > oneLine, "it wraps")
    #expect(problem.frame.width <= Theme.Bar.problemMaxWidth + 2 * Theme.Bar.shadowRoom + 0.5)
    #expect(root.bounds.contains(problem.frame.insetBy(dx: Theme.Bar.shadowRoom, dy: Theme.Bar.shadowRoom)))
    try shoot(root, size: root.bounds.size, as: "dyn-problem-toast-long.png")
}
