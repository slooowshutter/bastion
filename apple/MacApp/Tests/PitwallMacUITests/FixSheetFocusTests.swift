import AppKit
import Foundation
import PitwallKit
import Testing

@testable import PitwallMacUI

// Fix wave "mac", item 7 (25 Nov 2026). The terminal took the keyboard when
// its tab changed under the archive sheet (or the pull request sheet): the
// check of the sheets that hold the keyboard missed them, so a terminal that
// ended stole Return and Esc from the sheet. One check of every sheet now.

private let workspaceID = "11111111-2222-4333-8444-555555555555"

/// Box with one git project, one ready workspace and two terminals in it.
private func boxWithTwoTerminals() -> PWHostSnapshot {
    var project = PWProject()
    project.projectID = "p1"
    project.name = "fitfight"
    project.kind = .git
    var workspace = PWWorkspace()
    workspace.workspaceID = workspaceID
    workspace.projectID = "p1"
    workspace.name = "tie-break"
    workspace.branch = "marc/tie-break"
    workspace.state = .ready
    var snapshot = PWHostSnapshot()
    snapshot.projects = [project]
    snapshot.workspaces = [workspace]
    snapshot.terminals = ["t1", "t2"].map { id in
        var terminal = PWTerminalInfo()
        terminal.terminalID = id
        terminal.title = "zsh"
        terminal.state = .running
        terminal.cols = 80
        terminal.rows = 24
        terminal.workspaceID = workspaceID
        return terminal
    }
    return snapshot
}

@MainActor @Test func fix_aTerminalTabThatChangesUnderTheArchiveSheetLeavesTheKeyboardToTheSheet() async throws {
    try await withFixApp(snapshot: boxWithTwoTerminals()) { app, dock in
        let window = try #require(dock.window)
        try await a35Until("both terminals have a view") { app.surface(of: "t1") != nil && app.surface(of: "t2") != nil }
        app.work.show(workspaceID: workspaceID, onHost: "rec-box")
        app.select("t1")
        dock.rootView.layoutSubtreeIfNeeded()
        // With no sheet, the terminal whose tab comes in front takes the keyboard.
        try await a35Until("t1 has the keyboard") { window.firstResponder === app.surface(of: "t1") }

        app.archive.open()
        #expect(app.archive.hasSheet)
        window.makeFirstResponder(window)
        app.select("t2")
        dock.rootView.layoutSubtreeIfNeeded()
        #expect(app.surface(of: "t2")?.window != nil, "the terminal is on the screen, under the sheet")
        #expect(window.firstResponder !== app.surface(of: "t2"), "the sheet keeps the keyboard")
    }
}
