import AppKit
import Foundation
import BastionKit
import Testing

@testable import BastionMacUI

// Tests of card A927b: what A927's check found on the Projects page. A value
// typed for one project never lands in another; a list item may hold a comma;
// a second save before the host's update keeps the first; an edit is saved
// when the page or its window goes; a refused save can go again. Each "nothing
// sent" is proven by the host's commands in order, not by a wait. The page
// runs on `A927Rig.web()` with a host in memory; no window comes on the screen.

/// The base branches of the commands the host got, with their project.
private func bases(_ host: A927Host) async -> [String] {
    await host.updates.map { "\($0.projectID) \($0.hasSettings ? $0.settings.baseBranch : "-")" }
}

@MainActor @Test func a927b_aValueTypedForOneProjectNeverLandsInAnother() async throws {
    let rig = A927Rig.web()
    let server = try await rig.connect()
    let window = try A927Window(source: rig.source)
    defer { window.finish() }
    let root = try window.root

    // The project tab strip: the edit ends before another project shows, so its text goes to the project it was typed for.
    try a927Typing(window, .baseBranch, "typed-for-fitfight")
    try a927PickProject(root, ProjectSettingsRef(hostID: "home", projectID: "p-voice"))
    window.layout()
    #expect(rig.content.ref?.projectID == "p-voice")
    #expect(text(root, ProjectsRow.baseBranch.id) == "main", "voice-agent's own value")
    #expect(try a927Field(root, .baseBranch).currentEditor() == nil)
    try await waitUntil("the host got fitfight's value", seconds: 30) { await server.updates.count == 1 }
    #expect(await bases(server) == ["p-fitfight typed-for-fitfight"])
    // Leaving the field now sends nothing more: the next command is voice-agent's prefix, with no base branch.
    #expect(window.controller.window?.makeFirstResponder(nil) == true)
    #expect(type(root, ProjectsRow.branchPrefix.id, "voice/"))
    try await waitUntil("the host got voice-agent's prefix", seconds: 30) { await server.updates.count == 2 }
    #expect(await bases(server) == ["p-fitfight typed-for-fitfight", "p-voice -"])

    // A change of the selected workspace while the owner types: the text was for the project before, and goes.
    rig.source.choose(ProjectSettingsRef(hostID: "home", projectID: "p-fitfight"))
    window.layout()
    try a927Typing(window, .baseBranch, "typed-again-for-fitfight")
    rig.work.show(workspaceID: "w-f1", onHost: "home")
    rig.work.render()
    window.layout()
    #expect(rig.content.ref?.projectID == "p-bastion")
    #expect(text(root, ProjectsRow.baseBranch.id) == "main")
    #expect(try a927Field(root, .baseBranch).currentEditor() == nil, "the edit for fitfight went with it")
    #expect(window.controller.window?.makeFirstResponder(nil) == true)
    #expect(type(root, ProjectsRow.branchPrefix.id, "pit/"))
    try await waitUntil("the host got bastion's prefix", seconds: 30) { await server.updates.count == 3 }
    #expect(await bases(server) == ["p-fitfight typed-for-fitfight", "p-voice -", "p-bastion -"])

    // The window closes while the owner types: the text goes to the project shown, then another project's gear
    // opens the window on that one, with its own values.
    try a927Typing(window, .baseBranch, "typed-for-bastion")
    window.controller.window?.close()
    try await waitUntil("the host got bastion's value", seconds: 30) { await server.updates.count == 4 }
    #expect(await bases(server).last == "p-bastion typed-for-bastion")
    let list = WorkspaceListView(sections: rig.work.sections, selectedWorkspaceID: rig.work.selectedWorkspaceID)
    _ = host(list, size: NSSize(width: 320, height: 700))
    list.onAction = { rig.work.send($0) }
    #expect(press(list, WorkID.projectSettings("p-voice")))
    #expect(rig.opened == [.projects])
    window.layout()
    #expect(rig.content.ref?.projectID == "p-voice" && text(root, ProjectsRow.baseBranch.id) == "main")
    #expect(type(root, ProjectsRow.name.id, "voice"))
    try await waitUntil("the host got voice-agent's name", seconds: 30) { await server.updates.count == 5 }
    #expect(await bases(server) == ["p-fitfight typed-for-fitfight", "p-voice -", "p-bastion -", "p-bastion typed-for-bastion", "p-voice -"])
    await rig.stop()
}

@MainActor @Test func a927b_anEditIsSavedWhenThePageGoes() async throws {
    let rig = A927Rig.web()
    let host = try await rig.connect()
    let window = try A927Window(source: rig.source)
    defer { window.finish() }
    try a927Typing(window, .baseBranch, "on-the-way-out")
    #expect(rig.actions.isEmpty)
    window.model.page = .shortcuts
    window.layout()
    try await waitUntil("the host got the text of the page that went", seconds: 30) { await host.updates.count == 1 }
    #expect(await bases(host) == ["p-fitfight on-the-way-out"])
    await rig.stop()
}

@MainActor @Test func a927b_aListItemMayHoldAComma() async throws {
    let rig = A927Rig.web()
    let host = try await rig.connect()
    let window = try A927Window(source: rig.source)
    defer { window.finish() }
    let root = try window.root
    #expect(type(root, ProjectsRow.copyList.id, "assets/logo,v2.png\n.env"))
    try await waitUntil("the host got the list", seconds: 30) { await host.updates.count == 1 }
    let update = try #require(await host.updates.first)
    #expect(update.settings.copyList == ["assets/logo,v2.png", ".env"])
    rig.apply(update)
    window.layout()
    #expect(text(root, ProjectsRow.copyList.id) == "assets/logo,v2.png\n.env")
    // A list of several lines: its field grows to show each, and its row's name sits beside the first.
    let field = try a927Field(root, .copyList)
    let line = try a927Field(root, .baseBranch).frame.height
    #expect(field.frame.height > 2 * line - 4)
    try window.shot("a927b-list-graphite.png")
    await rig.stop()
}

@MainActor @Test func a927b_aSecondSaveBeforeTheHostsUpdateKeepsTheFirst() async throws {
    let rig = A927Rig.web()
    let host = try await rig.connect()
    let window = try A927Window(source: rig.source)
    defer { window.finish() }
    let root = try window.root

    // The base branch saved, then the switch clicked before the host's update: the second command keeps it.
    #expect(type(root, ProjectsRow.baseBranch.id, "release"))
    window.layout()
    #expect(try a927Switch(root, .approveSetup).accessibilityPerformPress())
    try await waitUntil("the host got both", seconds: 30) { await host.updates.count == 2 }
    let second = try #require(await host.updates.last)
    #expect(second.settings.baseBranch == "release" && !second.approveSetup && second.settings.setupCommand == "pnpm install")
    rig.apply(second)
    window.layout()

    // A new command typed and not saved: the switch waits, and says why.
    try a927Typing(window, .setupCommand, "npm ci")
    window.layout()
    #expect(try !a927Switch(root, .approveSetup).isEnabled)
    #expect(try !a927Switch(root, .approveSetup).accessibilityPerformPress())
    // Saved, on its way: the switch still waits, for the host to have the command it would approve.
    #expect(type(root, ProjectsRow.setupCommand.id, "npm ci"))
    window.layout()
    #expect(rig.content.setupInFlight && !rig.content.isEnabled(.approveSetup))
    #expect(try !a927Switch(root, .approveSetup).accessibilityPerformPress())
    try await waitUntil("the host got the command", seconds: 30) { await host.updates.count == 3 }
    let command = try #require(await host.updates.last)
    #expect(command.settings.setupCommand == "npm ci" && !command.approveSetup && command.settings.baseBranch == "release")
    // The host has it: the switch approves that command, the one the owner sees. (The field tells the row once
    // the page has drawn the host's value.)
    rig.apply(command)
    #expect(rig.content.isEnabled(.approveSetup))
    let toggle = try a927Switch(root, .approveSetup)
    try await waitUntil("the switch is on again", seconds: 30) {
        window.layout()
        return toggle.isEnabled
    }
    #expect(toggle.accessibilityPerformPress())
    try await waitUntil("the host got the approval", seconds: 30) { await host.updates.count == 4 }
    let approval = try #require(await host.updates.last)
    #expect(approval.approveSetup && approval.settings.setupCommand == "npm ci" && approval.settings.baseBranch == "release")
    // Each approval went with the command the host had then: the old one kept as it was, the new one once saved.
    #expect(await host.updates.map { "\($0.settings.setupCommand) \($0.approveSetup)" } == [
        "pnpm install true", "pnpm install false", "npm ci false", "npm ci true",
    ])
    await rig.stop()
}

@MainActor @Test func a927b_aRefusedSaveCanGoAgainAndItsErrorShowsOnce() async throws {
    let rig = A927Rig.web()
    let host = try await rig.connect()
    let window = try A927Window(source: rig.source)
    defer { window.finish() }
    let root = try window.root
    await host.set { command in
        guard case .updateProject? = command.body else { return nil }
        var error = BNError()
        error.message = "the base branch does not exist"
        return .error(error)
    }
    #expect(type(root, ProjectsRow.baseBranch.id, "trunk"))
    try await waitUntil("the error is on its row", seconds: 30) { rig.content.note(of: .baseBranch) != nil }
    window.layout()
    // Return on the same text tries again.
    #expect(type(root, ProjectsRow.baseBranch.id, "trunk"))
    try await waitUntil("the host got it again", seconds: 30) { await host.updates.count == 2 }
    #expect(await bases(host) == ["p-fitfight trunk", "p-fitfight trunk"])
    try await waitUntil("the error is on its row again", seconds: 30) { rig.content.note(of: .baseBranch) != nil }
    // A later save of several rows: its error under the title, the row's gone, so it shows once.
    let project = try #require(rig.content.project)
    var both = ProjectSettingsForm(project: project)
    both.baseBranch = "trunk"
    both.branchPrefix = "x/"
    rig.work.send(ProjectSettingsAction.save(try both.update().get()))
    try await waitUntil("the error is under the title", seconds: 30) { rig.content.notes[ProjectSettingsID.problem] != nil }
    #expect(rig.content.notes.count == 1)
    await rig.stop()
}

@MainActor @Test func a927b_spacesAroundABranchAreRefusedAsTheSheetRefusedThem() async throws {
    let rig = A927Rig.web()
    let host = try await rig.connect()
    let window = try A927Window(source: rig.source)
    defer { window.finish() }
    let root = try window.root
    #expect(type(root, ProjectsRow.baseBranch.id, " develop"))
    #expect(rig.content.note(of: .baseBranch) == ProjectSettingsForm.Problem.baseBranch.message)
    #expect(text(root, ProjectsRow.baseBranch.id) == " develop", "kept as typed, not trimmed")
    #expect(type(root, ProjectsRow.branchPrefix.id, "marc/ "))
    #expect(rig.content.note(of: .branchPrefix) == ProjectSettingsForm.Problem.branchPrefix.message)
    // A name is trimmed, as the sheet trimmed it. It is the first command the host gets.
    #expect(type(root, ProjectsRow.name.id, " fitfight two "))
    try await waitUntil("the host got the name", seconds: 30) { await host.updates.count == 1 }
    #expect(await host.updates.map(\.name) == ["fitfight two"])
    await rig.stop()
}
