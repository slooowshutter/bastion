import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

// Tests of card A16: the tick "Run this command by itself in new workspaces"
// of the project settings (CONTRACTS-2.md section 12, item 22), and the two
// fields of a terminal that part 2 added.

private func project(setup: String = "npm install", approved: Bool = false) -> BNProject {
    var p = BNProject()
    p.projectID = "p1"
    p.name = "ide"
    p.organizationID = "o1"
    p.settings.baseBranch = "main"
    p.settings.copyList = [".env*"]
    p.settings.setupCommand = setup
    p.setupApproved = approved
    return p
}

@Test func a16_theTickAsksForTheApprovalWithTheSettings() throws {
    // No tick: nothing is asked, and unchanged settings stay out of the command.
    var form = ProjectSettingsForm(project: project())
    #expect(!form.approveSetup)
    var update = try form.update().get()
    #expect(!update.approveSetup && !update.hasSettings)

    // The tick alone: the approval, and the settings with the text that is approved.
    form.approveSetup = true
    update = try form.update().get()
    #expect(update.approveSetup && update.hasSettings && update.settings.setupCommand == "npm install")
    #expect(update.settings.copyList == [".env*"] && update.settings.baseBranch == "main")

    // Another setting changes and there is no tick: saving never approves.
    form.approveSetup = false
    form.copyList = ".env*\nkeys.json"
    update = try form.update().get()
    #expect(!update.approveSetup && update.hasSettings)
}

@Test func a16_aNewTextOfTheCommandTakesTheTickAway() throws {
    var form = ProjectSettingsForm(project: project())
    form.approveSetup = true
    form.setupCommand = "npm ci"
    #expect(!form.approveSetup, "the owner approved another text")
    var update = try form.update().get()
    #expect(!update.approveSetup && update.hasSettings && update.settings.setupCommand == "npm ci")
    form.approveSetup = true
    update = try form.update().get()
    #expect(update.approveSetup && update.settings.setupCommand == "npm ci")

    // The same text again changes nothing.
    form.setupCommand = "npm ci"
    #expect(form.approveSetup)

    // An empty command has nothing to approve.
    form.setupCommand = "  "
    form.approveSetup = true
    update = try form.update().get()
    #expect(!update.approveSetup && update.settings.setupCommand.isEmpty)
}

@Test func a16_aCommandThatTheHostApprovedIsNotAskedAgain() throws {
    var form = ProjectSettingsForm(project: project(approved: true))
    #expect(form.approveSetup, "the form shows what the host has")
    form.name = "ide two"
    let rename = try form.update().get()
    #expect(!rename.hasSettings && !rename.approveSetup, "a rename alone still writes no bastion.json")

    // A new text is not approved, and the old text is what the host approved.
    form.setupCommand = "make setup"
    #expect(!form.approveSetup)
    form.setupCommand = "npm install"
    #expect(form.approveSetup)
    #expect(try !form.update().get().hasSettings)

    // The tick is the state that the host stores (CONTRACTS-2.md section
    // 6.1, step 7): a save of another setting sends it again as it stands.
    form.copyList = ".env*\nkeys.json"
    let other = try form.update().get()
    #expect(other.hasSettings && other.approveSetup, "a save with the tick on must not take the approval back")
}

@Test func a16_takingTheTickAwayAndSavingTakesTheApprovalBack() throws {
    var form = ProjectSettingsForm(project: project(approved: true))
    form.approveSetup = false
    // The tick alone counts as a change of the settings: the host must hear of it.
    let update = try form.update().get()
    #expect(update.hasSettings && !update.approveSetup && update.settings.setupCommand == "npm install")

    // The tick back on: the form says what the host has, and nothing is sent.
    form.approveSetup = true
    #expect(try !form.update().get().hasSettings)

    // A project with no command shows no tick, so it has none to send.
    var none = ProjectSettingsForm(project: project(setup: "", approved: true))
    #expect(try !none.update().get().hasSettings)
    none.copyList = ".env*\nkeys.json"
    let saved = try none.update().get()
    #expect(saved.hasSettings && !saved.approveSetup)
}

// Card A927: the tick is the switch "Run it by itself" of the Settings window's Projects page.
@MainActor @Test func a16_thePageShowsTheTickOnlyForACommand() async throws {
    let rig = A927Rig(project: project())
    let host = try await rig.connect()
    let form = ProjectSettingsForm(project: project())
    let window = try A927Window(source: rig.source)
    defer { window.finish() }
    let page = try window.root

    #expect(ProjectsRow.approveSetup.label == "Run it by itself")
    #expect(rig.content.isEnabled(.approveSetup) && rig.content.value(of: .approveSetup) == "false")
    #expect(text(page, ProjectSettingsID.setupCommand) == "npm install")
    // The web's order: the tick under the command, the rebuildable folders under it.
    let order = ProjectsRow.allCases
    #expect(order.firstIndex(of: .setupCommand).map { $0 + 1 } == order.firstIndex(of: .approveSetup))
    #expect(order.firstIndex(of: .approveSetup).map { $0 + 1 } == order.firstIndex(of: .rebuildable))

    // A click sends the form with the tick. The page keeps the host's form until the host sends the new one.
    #expect(try a927Switch(page, .approveSetup).accessibilityPerformPress())
    var ticked = form
    ticked.approveSetup = true
    #expect(rig.actions == [.change(ticked, row: ProjectSettingsID.approveSetup)])
    #expect(rig.content.value(of: .approveSetup) == "false", "the page never changes its own form")

    // It goes as the sheet's "Save" sent it: the approval with the settings.
    try await waitUntil("the host got the tick", seconds: 30) { await host.updates.count == 1 }
    let update = try #require(await host.updates.first)
    #expect(update.approveSetup && update.hasSettings && update.settings.setupCommand == "npm install")
    rig.apply(update)
    #expect(rig.content.value(of: .approveSetup) == "true")
    window.layout()
    #expect(try a927Switch(page, .approveSetup).isOn)

    // A new text of the command: the form that goes out has no tick.
    rig.actions = []
    #expect(type(page, ProjectSettingsID.setupCommand, "npm ci"))
    var typed = ProjectSettingsForm(project: try #require(rig.content.project))
    typed.setupCommand = "npm ci"
    #expect(!typed.approveSetup && rig.actions == [.change(typed, row: ProjectSettingsID.setupCommand)])
    try await waitUntil("the host got the command", seconds: 30) { await host.updates.count == 2 }
    let command = try #require(await host.updates.last)
    #expect(!command.approveSetup && command.settings.setupCommand == "npm ci")
    rig.apply(command)

    // An error of the host shows where a problem of the form shows: on the row.
    await host.set { command in
        guard case .updateProject? = command.body else { return nil }
        var error = BNError()
        error.message = "the base branch does not exist"
        return .error(error)
    }
    #expect(type(page, ProjectSettingsID.baseBranch, "trunk"))
    try await waitUntil("the error of the host is on its row", seconds: 30) { rig.content.note(of: .baseBranch) != nil }
    #expect(rig.content.note(of: .baseBranch) == "Home Mac did not save it: the base branch does not exist.")
    let png = try window.shot("a16-settings-tick.png")
    try png.write(to: shotsDir.appendingPathComponent("a16-settings-tick.png"))

    // No command: no tick.
    rig.update("home", "p1") { $0.settings.setupCommand = "" }
    #expect(!rig.content.isEnabled(.approveSetup) && rig.content.value(of: .approveSetup) == "false")
    await rig.stop()
}

@Test func a16_aTerminalRecordHoldsItsWorkspaceAndItsName() {
    var info = BNTerminalInfo()
    info.terminalID = "t1"
    info.workspaceID = "w1"
    info.name = "Setup"
    let record = TerminalRecord(info)
    #expect(record.workspaceID == "w1" && record.name == "Setup")
    let plain = TerminalRecord(id: "t2", title: "", folder: "", state: .running, epoch: 1, cols: 80, rows: 24, createdMs: 1, restarts: 0)
    #expect(plain.workspaceID.isEmpty && plain.name.isEmpty)
}
