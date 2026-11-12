import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Tests of card A16: the tick "Run this command by itself in new workspaces"
// of the project settings (CONTRACTS-2.md section 12, item 22), and the two
// fields of a terminal that part 2 added.

private func project(setup: String = "npm install", approved: Bool = false) -> PWProject {
    var p = PWProject()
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
    #expect(!rename.hasSettings && !rename.approveSetup, "a rename alone still writes no pitwall.json")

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

@MainActor @Test func a16_theSheetShowsTheTickOnlyForACommand() throws {
    let form = ProjectSettingsForm(project: project())
    let sheet = ProjectSettingsSheet(form: form, organizations: [makeOrganization("o1", "Personal")], sourceText: "From pitwall.json.")
    _ = host(sheet, size: ProjectSettingsSheet.size)
    var actions: [ProjectSettingsAction] = []
    sheet.onAction = { actions.append($0) }

    let tick = try #require(find(sheet, ProjectSettingsID.approveSetup) as? NSButton)
    #expect(tick.title == "Run this command by itself in new workspaces")
    #expect(!tick.isHidden && tick.state == .off)
    let field = try #require(find(sheet, ProjectSettingsID.setupCommand))
    #expect(topFrame(tick, in: sheet).minY >= topFrame(field, in: sheet).maxY, "the tick is under the field of the command")
    #expect(topFrame(tick, in: sheet).maxY <= topFrame(try #require(find(sheet, ProjectSettingsID.rebuildable)), in: sheet).minY - 18)

    // A click sends the form with the tick. The sheet keeps its own form.
    #expect(press(sheet, ProjectSettingsID.approveSetup))
    var ticked = form
    ticked.approveSetup = true
    #expect(actions == [.change(ticked)])
    #expect(sheet.form == form && tick.state == .off, "the sheet never changes its own form")
    sheet.form = ticked
    #expect(tick.state == .on)

    // "Save" sends the approval with the settings.
    actions = []
    #expect(press(sheet, ProjectSettingsID.save))
    guard case .save(let update)? = actions.first else {
        Issue.record("no save: \(actions)")
        return
    }
    #expect(update.approveSetup && update.hasSettings && update.settings.setupCommand == "npm install")

    // A new text of the command: the form that goes out has no tick.
    actions = []
    #expect(type(sheet, ProjectSettingsID.setupCommand, "npm ci"))
    var typed = ticked
    typed.setupCommand = "npm ci"
    #expect(!typed.approveSetup && actions == [.change(typed)])

    // An error of the host shows where a problem of the form shows.
    sheet.hostError = "the base branch does not exist"
    #expect(text(sheet, ProjectSettingsID.problem) == "the base branch does not exist")
    let png = try Snapshotter.png(of: sheet, size: ProjectSettingsSheet.size)
    try png.write(to: shotsDir.appendingPathComponent("a16-settings-tick.png"))
    // Everything of the sheet is inside it.
    let save = try #require(find(sheet, ProjectSettingsID.save))
    #expect(topFrame(save, in: sheet).maxY <= ProjectSettingsSheet.size.height - 12)

    // No command: no tick.
    var empty = form
    empty.setupCommand = ""
    sheet.form = empty
    #expect(tick.isHidden)
}

@Test func a16_aTerminalRecordHoldsItsWorkspaceAndItsName() {
    var info = PWTerminalInfo()
    info.terminalID = "t1"
    info.workspaceID = "w1"
    info.name = "Setup"
    let record = TerminalRecord(info)
    #expect(record.workspaceID == "w1" && record.name == "Setup")
    let plain = TerminalRecord(id: "t2", title: "", folder: "", state: .running, epoch: 1, cols: 80, rows: 24, createdMs: 1, restarts: 0)
    #expect(plain.workspaceID.isEmpty && plain.name.isEmpty)
}
