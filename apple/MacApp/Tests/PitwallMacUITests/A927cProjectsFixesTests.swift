import AppKit
import Foundation
import PitwallKit
import Testing

@testable import PitwallMacUI

// Tests of card A927c: what A927b's re-check found on the Projects page. A
// save's form never outlives the host's answer; a value changed back before
// the host's update goes; the switch never approves a command that the owner
// does not see saved; a control acts on the project it was drawn for; a
// field that closes with its window saves to its own project. Each "nothing
// sent" is proven by the host's commands in order. No window comes on the
// screen: `A927Window` is never shown.

/// What the host got, one line for each command: its project, its base branch (or "-" with no settings), its
/// setup command and whether it approves it.
private func sent(_ host: A927Host) async -> [String] {
    await host.updates.map { update in
        let settings = update.hasSettings ? "\(update.settings.baseBranch) \(update.settings.setupCommand) \(update.approveSetup)" : "-"
        return "\(update.projectID) \(update.branchPrefix) \(settings)"
    }
}

private let fitfight = ProjectSettingsRef(hostID: "home", projectID: "p-fitfight")
private let voice = ProjectSettingsRef(hostID: "home", projectID: "p-voice")

@MainActor @Test func a927c_aSavesFormEndsWithTheHostsAnswerSoAHandEditStays() async throws {
    let rig = A927Rig.web()
    let host = try await rig.connect()
    let window = try A927Window(source: rig.source)
    defer { window.finish() }
    #expect(type(try window.root, ProjectsRow.baseBranch.id, "release"))
    try await waitUntil("the host got the base branch", seconds: 30) { await host.updates.count == 1 }
    try await waitUntil("the host answered", seconds: 30) { !rig.work.isSaving(fitfight) }
    let first = try #require(await host.updates.first)

    // The page goes; the host's update comes while it is not drawn, then a hand edit of pitwall.json.
    window.model.page = .shortcuts
    window.layout()
    rig.apply(first)
    rig.update("home", "p-fitfight") {
        $0.settings.setupCommand = "make setup"
        $0.setupApproved = false
    }

    // Back on the page: the switch is off because the command is not approved, and it can be turned on.
    window.model.page = .projects
    window.layout()
    #expect(rig.content.value(of: .approveSetup) == "false" && rig.content.isEnabled(.approveSetup))
    // A change of the prefix alone keeps the hand edit: no settings, no approval.
    #expect(type(try window.root, ProjectsRow.branchPrefix.id, "x/"))
    try await waitUntil("the host got the prefix", seconds: 30) { await host.updates.count == 2 }
    #expect(await sent(host) == ["p-fitfight bern/ release pnpm install true", "p-fitfight x/ -"])
    await rig.stop()
}

@MainActor @Test func a927c_aValueChangedBackBeforeTheHostsUpdateGoesToo() async throws {
    let rig = A927Rig.web()
    let host = try await rig.connect()
    let window = try A927Window(source: rig.source)
    defer { window.finish() }
    let root = try window.root
    #expect(type(root, ProjectsRow.baseBranch.id, "release"))
    // Back to the host's value before its update: the host must hear of it too.
    #expect(type(root, ProjectsRow.baseBranch.id, "develop"))
    try await waitUntil("the host got both", seconds: 30) { await host.updates.count == 2 }
    #expect(await sent(host) == ["p-fitfight bern/ release pnpm install true", "p-fitfight bern/ develop pnpm install true"])
    await rig.stop()
}

@MainActor @Test func a927c_afterAHostsErrorTheSwitchWaitsForTheCommandTheOwnerSees() async throws {
    let rig = A927Rig.web()
    let host = try await rig.connect()
    let window = try A927Window(source: rig.source)
    defer { window.finish() }
    let root = try window.root
    await host.set { command in
        guard case .updateProject? = command.body else { return nil }
        var error = PWError()
        error.message = "the command cannot be saved"
        return .error(error)
    }
    #expect(type(root, ProjectsRow.setupCommand.id, "npm ci"))
    try await waitUntil("the error is on the command's row", seconds: 30) { rig.content.note(of: .setupCommand) != nil }
    window.layout()
    // The field shows "npm ci", the host has "pnpm install": the switch is off.
    #expect(text(root, ProjectsRow.setupCommand.id) == "npm ci")
    #expect(try !a927Switch(root, .approveSetup).isEnabled)
    #expect(try !a927Switch(root, .approveSetup).accessibilityPerformPress())
    // Escape puts the host's command back, and its error goes: the switch is on again, for that command.
    let nsWindow = try #require(window.controller.window)
    #expect(nsWindow.makeFirstResponder(try a927Field(root, .setupCommand)))
    let editor = try #require(try a927Field(root, .setupCommand).currentEditor() as? NSTextView)
    editor.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
    window.layout()
    #expect(text(root, ProjectsRow.setupCommand.id) == "pnpm install" && rig.content.note(of: .setupCommand) == nil)
    let toggle = try a927Switch(root, .approveSetup)
    try await waitUntil("the switch is on again", seconds: 30) {
        window.layout()
        return toggle.isEnabled
    }
    await host.set { _ in nil }
    #expect(try a927Switch(root, .approveSetup).accessibilityPerformPress())
    try await waitUntil("the host got the switch", seconds: 30) { await host.updates.count == 2 }
    #expect(await sent(host) == ["p-fitfight bern/ develop npm ci false", "p-fitfight bern/ develop pnpm install false"])
    await rig.stop()
}

@MainActor @Test func a927c_theSwitchAndTheMenuActOnTheProjectTheyWereDrawnFor() async throws {
    let rig = A927Rig.web()
    let host = try await rig.connect()
    let window = try A927Window(source: rig.source)
    defer { window.finish() }
    let root = try window.root
    let toggle = try a927Switch(root, .approveSetup)
    let organizations = try a927Menu(root, ProjectSettingsID.organization)
    // Another project is shown before the page draws again: the switch and the menu drawn for fitfight do nothing.
    rig.source.choose(voice)
    rig.actions = []
    #expect(toggle.accessibilityPerformPress())
    organizations.performActionForItem(at: 0)
    #expect(rig.actions.isEmpty, "nothing for voice-agent")
    // The page drawn again, voice-agent's own switch: the host's first command is that one.
    window.layout()
    #expect(try a927Switch(root, .approveSetup).accessibilityPerformPress())
    try await waitUntil("the host got voice-agent's switch", seconds: 30) { await host.updates.count == 1 }
    #expect(await sent(host) == ["p-voice amman-v2/ main uv sync true"])
    await rig.stop()
}

@MainActor @Test func a927c_aFieldThatClosesWithItsWindowSavesToItsOwnProject() async throws {
    let rig = A927Rig.web()
    let host = try await rig.connect()
    let window = try A927Window(source: rig.source)
    defer { window.finish() }
    try a927Typing(window, .baseBranch, "typed-for-fitfight")
    // The window closes, and another project shows before the save goes.
    window.controller.window?.close()
    rig.source.choose(voice)
    try window.root.layoutSubtreeIfNeeded()
    try await waitUntil("the host got the text", seconds: 30) { await host.updates.count == 1 }
    #expect(await sent(host) == ["p-fitfight bern/ typed-for-fitfight pnpm install true"])
    await rig.stop()
}

@MainActor @Test func a927c_aProjectRemovedWhileTheOwnerTypesTakesItsTextWithIt() async throws {
    let rig = A927Rig.web()
    let host = try await rig.connect()
    rig.source.choose(voice)
    let window = try A927Window(source: rig.source)
    defer { window.finish() }
    let root = try window.root
    try a927Typing(window, .baseBranch, "typed-for-voice")
    // The host removes voice-agent: the page shows the workspace's project, and the text goes.
    for index in rig.hosts.indices where rig.hosts[index].chip.id == "home" {
        rig.hosts[index].work.projects.removeAll { $0.projectID == "p-voice" }
    }
    window.layout()
    #expect(rig.content.ref == fitfight && text(root, ProjectsRow.baseBranch.id) == "develop")
    #expect(window.controller.window?.makeFirstResponder(nil) == true)
    // The host's first command is the next one typed.
    #expect(type(root, ProjectsRow.branchPrefix.id, "x/"))
    try await waitUntil("the host got the prefix", seconds: 30) { await host.updates.count == 1 }
    #expect(await sent(host) == ["p-fitfight x/ -"])
    await rig.stop()
}

@MainActor @Test func a927c_twoFieldsInARowThenAnotherProjectEachSaveToFitfight() async throws {
    let rig = A927Rig.web()
    let host = try await rig.connect()
    let window = try A927Window(source: rig.source)
    defer { window.finish() }
    let root = try window.root
    try a927Typing(window, .baseBranch, "two-a")
    // Into the next field: the first one's edit ends and saves.
    try a927Typing(window, .branchPrefix, "two/")
    try await waitUntil("the host got the base branch", seconds: 30) { await host.updates.count == 1 }
    // The picker: the second one's edit ends first, for fitfight too.
    try a927Menu(root, ProjectSettingsID.picker).performActionForItem(at: 2)
    window.layout()
    try await waitUntil("the host got the prefix", seconds: 30) { await host.updates.count == 2 }
    #expect(rig.content.ref == voice && text(root, ProjectsRow.branchPrefix.id) == "amman-v2/")
    // Nothing for voice-agent until its own field: the host's third command is its name.
    #expect(type(root, ProjectsRow.name.id, "voice"))
    try await waitUntil("the host got voice-agent's name", seconds: 30) { await host.updates.count == 3 }
    // The prefix starts from the base branch sent: the host has it, so the prefix goes alone.
    #expect(await sent(host) == ["p-fitfight bern/ two-a pnpm install true", "p-fitfight two/ -", "p-voice amman-v2/ -"])
    await rig.stop()
}
