import AppKit
import Foundation
import PitwallKit
import Testing

@testable import PitwallMacUI

// Extra tests of card A805: the states with no item, the order of the
// items, the count of a changed copy, what typing sends, and the pictures.

private let xHome = MoveMenuHost(recordID: "rec-home", hostID: "host-home", name: "home-mac", isLocal: false, connected: true, hasMove: true)
private let xBox = MoveMenuHost(recordID: "rec-box", hostID: "host-box", name: "build-box", isLocal: false, connected: true, hasMove: true)
private let xLab = MoveMenuHost(recordID: "rec-lab", hostID: "host-lab", name: "lab-16", isLocal: false, connected: true, hasMove: true)
private let xLocal = MoveMenuHost(recordID: "rec-local", hostID: "host-local", name: "This Mac", isLocal: true, connected: true, hasMove: true)

private func xWorkspace(_ state: PWWorkspaceState = .ready) -> PWWorkspace {
    var workspace = PWWorkspace()
    workspace.workspaceID = "11111111-2222-4333-8444-555555555555"
    workspace.name = "tie-break"
    workspace.state = state
    return workspace
}

@Test func a805_noItemInAnyStateButReady() {
    let states: [PWWorkspaceState] = [.creating, .failed, .archiving, .archived, .restoring, .moving, .moved]
    for state in states {
        let items = WorkspaceMoveMenu.items(for: xWorkspace(state), on: "rec-home", hosts: [xHome, xBox, xLocal], moveRuns: false)
        #expect(items.isEmpty, "\(state)")
    }
    #expect(!WorkspaceMoveMenu.items(for: xWorkspace(.ready), on: "rec-home", hosts: [xHome, xBox, xLocal], moveRuns: false).isEmpty)
}

@Test func a805_itemsComeInOrder() {
    var workspace = xWorkspace()
    workspace.cameFromHostID = "host-lab"
    let items = WorkspaceMoveMenu.items(for: workspace, on: "rec-home", hosts: [xLab, xHome, xBox, xLocal], moveRuns: false)
    #expect(items.map(\.title) == ["lab-16", "build-box", "Take offline", "Send back to lab-16"])
    #expect(items.map(\.kind) == [.moveTo, .moveTo, .takeOffline, .sendBack])
}

@Test func a805_oneFileIsNotFiles() {
    var sheet = OldCopyModel(kind: .oldCopy, workspaceID: "w", workspaceName: "tie-break", hostName: "home-mac")
    sheet.refused(CommandError(code: .failedPrecondition, message: "the old copy changed after the move: 1 files"))
    #expect(sheet.secondText.hasPrefix("1 file of the old copy") && !sheet.secondText.contains("1 files"))
}

@Test func a805_anotherCodeIsAnError() {
    var sheet = OldCopyModel(kind: .oldCopy, workspaceID: "w", workspaceName: "tie-break", hostName: "home-mac")
    sheet.refused(CommandError(code: .toolFailed, message: "the old copy changed after the move: 3 files"))
    #expect(sheet.changedFiles == nil && sheet.error == "the old copy changed after the move: 3 files" && sheet.secondText.isEmpty)
    sheet.refused(CommandError(code: .failedPrecondition, message: "the old copy changed after the move: many files"))
    #expect(sheet.changedFiles == nil && sheet.error == "the old copy changed after the move: many files")
    // A half-made copy never asks twice.
    var half = OldCopyModel(kind: .halfMade, workspaceID: "w", workspaceName: "tie-break", hostName: "build-box")
    half.refused(CommandError(code: .failedPrecondition, message: "the old copy changed after the move: 3 files"))
    #expect(half.changedFiles == nil && !half.error.isEmpty)
}

@MainActor @Test func a805_typingSendsAndChangesNothing() {
    let model = OldCopyModel(kind: .oldCopy, workspaceID: "w", workspaceName: "tie-break", hostName: "home-mac")
    let sheet = OldCopyView(model: model)
    let window = host(sheet, size: OldCopyView.size)
    defer { window.close() }
    let seen = Seen<OldCopyAction>()
    sheet.onAction = { seen.actions.append($0) }
    guard let field = find(sheet, OldCopyID.name) as? NSTextField else {
        Issue.record("no name field")
        return
    }
    field.stringValue = "tie-break"
    NotificationCenter.default.post(name: NSControl.textDidChangeNotification, object: field)
    #expect(seen.actions == [.typed("tie-break")])
    #expect(sheet.model == model && !isOn(sheet, OldCopyID.remove), "the model decides, not the view")
    // A click on the off button sends nothing.
    (find(sheet, OldCopyID.remove) as? NSButton)?.performClick(nil)
    #expect(seen.actions == [.typed("tie-break")])
    var typed = model
    typed.typed = "tie-break"
    sheet.model = typed
    #expect(isOn(sheet, OldCopyID.remove))
    (find(sheet, OldCopyID.remove) as? NSButton)?.performClick(nil)
    #expect(seen.actions.last == .remove(name: "tie-break", evenIfChanged: false))
}

@MainActor @Test func a805_menuOfARunningMoveIsOff() throws {
    var workspace = xWorkspace()
    workspace.cameFromHostID = "host-box"
    let items = WorkspaceMoveMenu.items(for: workspace, on: "rec-home", hosts: [xHome, xBox, xLocal], moveRuns: true)
    var picked = 0
    let menu = WorkspaceMoveMenu.add(items, to: nil) { _ in picked += 1 }
    menu.update()
    let moveTo = try #require(menu.items.first { $0.identifier?.rawValue == WorkspaceMoveMenuID.moveTo })
    moveTo.submenu?.update()
    #expect(menu.items.count == 3 && menu.items.allSatisfy { !$0.isEnabled })
    #expect(moveTo.submenu?.items.allSatisfy { !$0.isEnabled } == true)
    menu.performActionForItem(at: 1)
    #expect(picked == 0)
}

@Test func a805_secondTypedNameNeedsARefusal() {
    var sheet = OldCopyModel(kind: .oldCopy, workspaceID: "w", workspaceName: "tie-break", hostName: "h")
    sheet.typed = "tie-break"
    sheet.typedAgain = "tie-break"
    #expect(!sheet.evenIfChanged)
    sheet.refused(CommandError(code: .failedPrecondition, message: "the old copy changed after the move: 2 files"))
    #expect(sheet.typedAgain.isEmpty && !sheet.evenIfChanged)
    sheet.typedAgain = "tie-break"
    sheet.refused(CommandError(code: .failedPrecondition, message: "the old copy changed after the move: 4 files"))
    #expect(sheet.changedFiles == 4 && sheet.typedAgain.isEmpty)
}

@MainActor @Test func a805_longHostNameKeepsTheLayout() {
    var model = OldCopyModel(kind: .oldCopy, workspaceID: "w", workspaceName: "tie-break", hostName: String(repeating: "very-long-host-", count: 12))
    model.typed = "tie-break"
    model.refused(CommandError(code: .failedPrecondition, message: "the old copy changed after the move: 3 files"))
    model.error = "this workspace is moving"
    let view = OldCopyView(model: model)
    let window = host(view, size: NSSize(width: OldCopyView.size.width, height: view.neededHeight))
    defer { window.close() }
    view.layoutSubtreeIfNeeded()
    let again = find(view, OldCopyID.nameAgain)?.superview?.frame ?? .zero
    let problem = find(view, OldCopyID.problem)?.frame ?? .zero
    #expect(again.maxY <= problem.minY && problem.maxY <= view.frame.height)
}

@MainActor @Test func a805_picturesOfTheLook() throws {
    let size = NSSize(width: 900, height: WorkspaceBarView.height)
    var moving = xWorkspace(.moving)
    moving.step = .moveOut

    func bar(_ model: MoveBarModel?, as name: String) throws {
        let model = try #require(model)
        let view = MoveBarView(model: model)
        let window = host(view, size: size)
        defer { window.close() }
        view.layoutSubtreeIfNeeded()
        _ = try shoot(view, size: size, as: name)
    }
    let progress = MoveProgress(moveID: "m", phase: .carrying, sent: 48_000_000, total: 120_000_000)
    try bar(MoveBarModel.make(moving, running: progress, targetName: "build-box", bothConnected: true), as: "a805-bar-running.png")
    try bar(MoveBarModel.make(moving, running: nil, targetName: "build-box", bothConnected: true), as: "a805-bar-moving-elsewhere.png")
    var stopped = xWorkspace(.moving)
    stopped.step = .moveIn
    stopped.error.message = "git could not add the worktree"
    try bar(MoveBarModel.make(stopped, running: nil, targetName: "", bothConnected: true), as: "a805-bar-target-stopped.png")

    func sheet(_ model: OldCopyModel, as name: String) throws {
        let view = OldCopyView(model: model)
        let size = NSSize(width: OldCopyView.size.width, height: view.neededHeight)
        let window = host(view, size: size)
        defer { window.close() }
        view.layoutSubtreeIfNeeded()
        _ = try shoot(view, size: size, as: name)
    }
    var old = OldCopyModel(kind: .oldCopy, workspaceID: "w", workspaceName: "tie-break", hostName: "home-mac")
    try sheet(old, as: "a805-sheet-old-copy.png")
    old.typed = "tie-break"
    old.refused(CommandError(code: .failedPrecondition, message: "the old copy changed after the move: 3 files"))
    old.typedAgain = "tie-"
    old.error = "this workspace is moving"
    try sheet(old, as: "a805-sheet-old-copy-second.png")
    var half = OldCopyModel(kind: .halfMade, workspaceID: "w", workspaceName: "tie-break", hostName: "build-box")
    half.typed = "tie-break"
    half.refused(CommandError(code: .failedPrecondition, message: "this workspace is moving"))
    try sheet(half, as: "a805-sheet-half-made.png")
}
