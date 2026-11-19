import AppKit
import Foundation
import PitwallKit
import Testing

@testable import PitwallMacUI

// Acceptance tests of card A805: the move items of the workspace header,
// the rows and the bar of a workspace that moves or moved, "Remove the old
// copy" and "Remove the half-made copy" (CONTRACTS-8.md section 9, 7.9,
// 7.12). Each test first calls a function of A805, so before the card it
// stops at `notBuilt("A805")`.

private let a805Home = MoveMenuHost(recordID: "rec-home", hostID: "host-home", name: "home-mac", isLocal: false, connected: true, hasMove: true)
private let a805Box = MoveMenuHost(recordID: "rec-box", hostID: "host-box", name: "build-box", isLocal: false, connected: true, hasMove: true)
private let a805Local = MoveMenuHost(recordID: "rec-local", hostID: "host-local", name: "This Mac", isLocal: true, connected: true, hasMove: true)

private func a805Workspace(_ state: PWWorkspaceState = .ready, cameFrom: String = "", movedTo: String = "") -> PWWorkspace {
    var workspace = PWWorkspace()
    workspace.workspaceID = "11111111-2222-4333-8444-555555555555"
    workspace.name = "tie-break"
    workspace.state = state
    workspace.cameFromHostID = cameFrom
    workspace.movedToHostID = movedTo
    return workspace
}

@Test func a805_moveToListsMoveHosts() {
    var old = a805Box
    old.recordID = "rec-old"
    old.hasMove = false
    var away = a805Box
    away.recordID = "rec-away"
    away.connected = false
    let items = WorkspaceMoveMenu.items(for: a805Workspace(), on: "rec-home", hosts: [a805Home, a805Box, old, away, a805Local], moveRuns: false)
    let moveTo = items.filter { $0.kind == .moveTo }
    #expect(moveTo.map(\.targetRecordID) == ["rec-box"], "connected, with the feature move, not here, not the Local engine")
    #expect(moveTo.first?.title == "build-box" && moveTo.allSatisfy(\.isOn))
    // One move at a time: every item is off while one runs.
    let running = WorkspaceMoveMenu.items(for: a805Workspace(), on: "rec-home", hosts: [a805Home, a805Box, a805Local], moveRuns: true)
    #expect(!running.isEmpty && running.allSatisfy { !$0.isOn })
    // Only a READY workspace on a host with move.
    #expect(WorkspaceMoveMenu.items(for: a805Workspace(.archived), on: "rec-home", hosts: [a805Home, a805Box], moveRuns: false).isEmpty)
    var noMove = a805Home
    noMove.hasMove = false
    #expect(WorkspaceMoveMenu.items(for: a805Workspace(), on: "rec-home", hosts: [noMove, a805Box], moveRuns: false).isEmpty)
}

@Test func a805_takeOfflineTargetsLocal() {
    let items = WorkspaceMoveMenu.items(for: a805Workspace(), on: "rec-box", hosts: [a805Box, a805Local], moveRuns: false)
    let offline = items.filter { $0.kind == .takeOffline }
    #expect(offline.map(\.targetRecordID) == ["rec-local"])
    #expect(offline.first?.title == "Take offline")
    // A workspace on the Local engine is offline already.
    #expect(WorkspaceMoveMenu.items(for: a805Workspace(), on: "rec-local", hosts: [a805Box, a805Local], moveRuns: false).allSatisfy { $0.kind != .takeOffline })
    // A Local engine with no move.
    var old = a805Local
    old.hasMove = false
    #expect(WorkspaceMoveMenu.items(for: a805Workspace(), on: "rec-box", hosts: [a805Box, old], moveRuns: false).allSatisfy { $0.kind != .takeOffline })
}

@Test func a805_sendBackNamesSource() {
    let back = WorkspaceMoveMenu.items(for: a805Workspace(cameFrom: "host-box"), on: "rec-local", hosts: [a805Box, a805Local], moveRuns: false)
    let send = back.filter { $0.kind == .sendBack }
    #expect(send.map(\.title) == ["Send back to build-box"] && send.map(\.targetRecordID) == ["rec-box"])
    // A host that the app does not hold, or that is not connected: no item.
    #expect(
        WorkspaceMoveMenu.items(for: a805Workspace(cameFrom: "host-unknown"), on: "rec-local", hosts: [a805Box, a805Local], moveRuns: false)
            .allSatisfy { $0.kind != .sendBack })
    var away = a805Box
    away.connected = false
    #expect(
        WorkspaceMoveMenu.items(for: a805Workspace(cameFrom: "host-box"), on: "rec-local", hosts: [away, a805Local], moveRuns: false)
            .allSatisfy { $0.kind != .sendBack })
}

@MainActor @Test func a805_menuPicksAnItem() throws {
    let items = WorkspaceMoveMenu.items(for: a805Workspace(cameFrom: "host-box"), on: "rec-home", hosts: [a805Home, a805Box, a805Local], moveRuns: false)
    var picked: [MoveMenuItem] = []
    let menu = WorkspaceMoveMenu.add(items, to: nil) { picked.append($0) }
    let moveTo = try #require(menu.items.first { $0.identifier?.rawValue == WorkspaceMoveMenuID.moveTo })
    let submenu = try #require(moveTo.submenu)
    let box = try #require(submenu.items.firstIndex { $0.identifier?.rawValue == WorkspaceMoveMenuID.moveToHost("rec-box") })
    submenu.performActionForItem(at: box)
    let offline = try #require(menu.items.firstIndex { $0.identifier?.rawValue == WorkspaceMoveMenuID.takeOffline })
    menu.performActionForItem(at: offline)
    #expect(picked.map(\.kind) == [.moveTo, .takeOffline])
    #expect(picked.map(\.targetRecordID) == ["rec-box", "rec-local"])
}

@Test func a805_movedRowReadOnly() {
    let moved = a805Workspace(.moved, movedTo: "host-box")
    let names = { (hostID: String) -> String? in hostID == "host-box" ? "build-box" : nil }
    #expect(WorkspaceMoveRows.detail(moved, hostName: names) == "On build-box")
    #expect(WorkspaceMoveRows.detail(a805Workspace(.moved, movedTo: "host-gone"), hostName: names) == "On another host")
    #expect(WorkspaceMoveRows.detail(a805Workspace(.moving), hostName: names) == "Moving")
    #expect(WorkspaceMoveRows.detail(a805Workspace(.ready), hostName: names) == nil)
    #expect(WorkspaceMoveRows.isReadOnly(moved) && WorkspaceMoveRows.isReadOnly(a805Workspace(.moving)))
    #expect(!WorkspaceMoveRows.isReadOnly(a805Workspace(.ready)) && !WorkspaceMoveRows.isReadOnly(a805Workspace(.archived)))

    let items = WorkspaceMoveRows.movedItems(moved, hostName: "build-box", connected: true)
    #expect(items == [MovedRowItem(kind: .showOn, title: "Show on build-box", isOn: true), MovedRowItem(kind: .removeOldCopy, title: "Remove the old copy…", isOn: true)])
    let unknown = WorkspaceMoveRows.movedItems(moved, hostName: nil, connected: false)
    #expect(unknown.first == MovedRowItem(kind: .showOn, title: "Show on another host", isOn: false))

    // The list: the row of a moved workspace gets its line.
    var state = WorkState()
    var organization = PWOrganization()
    organization.organizationID = "org"
    state.organizations = [organization]
    var project = PWProject()
    project.projectID = "proj"
    project.organizationID = "org"
    project.kind = .git
    state.projects = [project]
    var row = moved
    row.projectID = "proj"
    state.workspaces = [row]
    let sections = WorkspaceMoveRows.apply(WorkspaceList.sections(state), workspaces: state.workspaces, hostName: names)
    #expect(sections.first?.projects.first?.rows.first?.detail == "On build-box")
}

@Test func a805_movingBar() {
    var moving = a805Workspace(.moving)
    moving.step = .moveOut
    let running = MoveProgress(moveID: "m", phase: .carrying, sent: 30, total: 120)
    let here = MoveBarModel.make(moving, running: running, targetName: "build-box", bothConnected: true)
    #expect(here?.text == "Moving to build-box…" && here?.fraction == 0.25 && here?.buttons == [])
    let other = MoveBarModel.make(moving, running: nil, targetName: "build-box", bothConnected: true)
    #expect(other?.text == "Moving" && other?.buttons == [.goOn, .cancelMove] && other?.fraction == nil)
    #expect(MoveBarModel.make(moving, running: nil, targetName: "", bothConnected: false)?.buttons == [])
    #expect(MoveBarModel.make(a805Workspace(.ready), running: nil, targetName: "", bothConnected: true) == nil)
}

@Test func a805_removeHalfMade() {
    var target = a805Workspace(.moving)
    target.step = .moveIn
    target.error.code = .toolFailed
    target.error.message = "git could not add the worktree"
    let bar = MoveBarModel.make(target, running: nil, targetName: "", bothConnected: false)
    #expect(bar?.buttons == [.tryAgain, .removeHalfMade])
    #expect(bar?.text.contains("git could not add the worktree") == true)

    var sheet = OldCopyModel(kind: .halfMade, workspaceID: target.workspaceID, workspaceName: "tie-break", hostName: "build-box")
    #expect(sheet.title == "Remove the half-made copy of tie-break?")
    #expect(!sheet.canRemove)
    sheet.typed = "tie-break"
    #expect(sheet.canRemove && !sheet.evenIfChanged)
    // A refusal of another kind is shown, and asks nothing more.
    sheet.isRemoving = true
    sheet.refused(CommandError(code: .failedPrecondition, message: "this workspace is moving"))
    #expect(sheet.error == "this workspace is moving" && sheet.changedFiles == nil && !sheet.isRemoving)
}

@Test func a805_removeOldCopyTypesName() {
    var sheet = OldCopyModel(kind: .oldCopy, workspaceID: "w", workspaceName: "tie-break", hostName: "home-mac")
    #expect(sheet.title == "Remove the old copy of tie-break?")
    for typed in ["", "tie-brea", "Tie-break", "tie-break ", " tie-break"] {
        sheet.typed = typed
        #expect(!sheet.canRemove, "'\(typed)'")
    }
    sheet.typed = "tie-break"
    #expect(sheet.canRemove && !sheet.evenIfChanged)
    sheet.isRemoving = true
    #expect(!sheet.canRemove, "one removal at a time")
}

@Test func a805_changedOldCopyAsksTwice() {
    var sheet = OldCopyModel(kind: .oldCopy, workspaceID: "w", workspaceName: "tie-break", hostName: "home-mac")
    sheet.typed = "tie-break"
    sheet.isRemoving = true
    sheet.refused(CommandError(code: .failedPrecondition, message: "the old copy changed after the move: 3 files"))
    #expect(sheet.changedFiles == 3 && !sheet.isRemoving)
    #expect(sheet.secondText.contains("3 files"))
    #expect(!sheet.canRemove, "the second typed confirmation first")
    sheet.typedAgain = "tie-break"
    #expect(sheet.canRemove && sheet.evenIfChanged)

    var one = OldCopyModel(kind: .oldCopy, workspaceID: "w", workspaceName: "tie-break", hostName: "home-mac")
    one.refused(CommandError(code: .failedPrecondition, message: "the old copy changed after the move: 1 files"))
    #expect(one.changedFiles == 1 && one.secondText.contains("1 file") && !one.secondText.contains("1 files"))
}

@MainActor @Test func a805_theSheetsAndTheBarFollowTheirModels() throws {
    var model = OldCopyModel(kind: .oldCopy, workspaceID: "w", workspaceName: "tie-break", hostName: "home-mac")
    let sheet = OldCopyView(model: model)
    let window = host(sheet, size: OldCopyView.size)
    defer { window.close() }
    sheet.layoutSubtreeIfNeeded()
    #expect(text(sheet, OldCopyID.heading) == "Remove the old copy of tie-break?")
    #expect(!isOn(sheet, OldCopyID.remove) && isOn(sheet, OldCopyID.cancel) && !isShown(sheet, OldCopyID.nameAgain))
    model.typed = "tie-break"
    model.refused(CommandError(code: .failedPrecondition, message: "the old copy changed after the move: 3 files"))
    sheet.model = model
    sheet.layoutSubtreeIfNeeded()
    #expect(isShown(sheet, OldCopyID.second) && isShown(sheet, OldCopyID.nameAgain) && !isOn(sheet, OldCopyID.remove))
    _ = try shoot(sheet, size: OldCopyView.size, as: "a805-old-copy-changed.png")

    var target = a805Workspace(.moving)
    target.step = .moveIn
    target.error.message = "git could not add the worktree"
    let barModel = try #require(MoveBarModel.make(target, running: nil, targetName: "", bothConnected: false))
    let bar = MoveBarView(model: barModel)
    let barWindow = host(bar, size: NSSize(width: 900, height: WorkspaceBarView.height))
    defer { barWindow.close() }
    bar.layoutSubtreeIfNeeded()
    let seen = Seen<MoveBarButton>()
    bar.onAction = { seen.actions.append($0) }
    (find(bar, MoveBarID.removeHalfMade) as? NSButton)?.performClick(nil)
    (find(bar, MoveBarID.tryAgain) as? NSButton)?.performClick(nil)
    #expect(seen.actions == [.removeHalfMade, .tryAgain])
    _ = try shoot(bar, size: NSSize(width: 900, height: WorkspaceBarView.height), as: "a805-half-made-bar.png")
}
