import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Acceptance tests of card A14: the settings of a project.

private var project: PWProject {
    var p = PWProject()
    p.projectID = "p1"
    p.name = "ide"
    p.organizationID = "o1"
    p.branchPrefix = "marc/"
    p.settings.baseBranch = "main"
    p.settings.copyList = [".env*", "config/local.json"]
    p.settings.sharedFolders = ["data"]
    p.settings.setupCommand = "npm install"
    return p
}

@Test func a14_theFormHoldsTheProjectAndGivesTheCommand() throws {
    var form = ProjectSettingsForm(project: project)
    #expect(form.copyList == ".env*\nconfig/local.json" && form.sharedFolders == "data" && form.rebuildable.isEmpty)
    #expect(form.name == "ide" && form.baseBranch == "main" && form.branchPrefix == "marc/" && form.organizationID == "o1")

    form.name = "  ide two "
    form.copyList = " .env* \n\n.env*\nsecrets/key.pem\n"
    form.setupCommand = "  make setup\n"
    form.rebuildable = "dist\nbuild"
    form.organizationID = "o2"
    let update = try form.update().get()
    #expect(update.projectID == "p1" && update.name == "ide two" && update.organizationID == "o2" && update.branchPrefix == "marc/")
    #expect(update.settings.copyList == [".env*", "secrets/key.pem"])
    #expect(update.settings.sharedFolders == ["data"] && update.settings.rebuildable == ["dist", "build"])
    #expect(update.settings.setupCommand == "make setup" && update.settings.baseBranch == "main")
    #expect(update.hasSettings)

    // A new name alone: the settings are left out, so the host does not touch pitwall.json.
    var renamed = ProjectSettingsForm(project: project)
    renamed.name = "ide two"
    renamed.branchPrefix = ""
    renamed.copyList = ".env*\n\nconfig/local.json  "
    let rename = try renamed.update().get()
    #expect(!rename.hasSettings && rename.name == "ide two" && rename.branchPrefix == "")
}

@Test func a14_theFirstProblemIsNamed() {
    func problem(_ change: (inout ProjectSettingsForm) -> Void) -> ProjectSettingsForm.Problem? {
        var form = ProjectSettingsForm(project: project)
        change(&form)
        if case .failure(let problem) = form.update() { return problem }
        return nil
    }
    #expect(problem { _ in } == nil)
    #expect(problem { $0.name = "  " } == .name)
    #expect(problem { $0.name = "a/b" } == .name)
    #expect(problem { $0.name = String(repeating: "n", count: 65) } == .name)
    #expect(problem { $0.baseBranch = "" } == .baseBranch)
    #expect(problem { $0.baseBranch = "my branch" } == .baseBranch)
    #expect(problem { $0.copyList = ".env*\n../outside" } == .path(field: "copyList", line: "../outside"))
    #expect(problem { $0.sharedFolders = "/abs" } == .path(field: "sharedFolders", line: "/abs"))
    #expect(problem { $0.rebuildable = "a//b" } == .path(field: "rebuildable", line: "a//b"))
    #expect(problem { $0.branchPrefix = "-x" } == .branchPrefix)
    #expect(problem { $0.branchPrefix = "a..b/" } == .branchPrefix)
    #expect(problem { $0.branchPrefix = "" } == nil)
    // The order: the name comes before a path.
    #expect(problem { $0.name = ""; $0.copyList = "/abs" } == .name)

    for good in ["a", ".env*", "a/b/c", "a b", "..a"] { #expect(ProjectSettingsForm.isValidPath(good), "\(good)") }
    for bad in ["", "/a", "a/", "a//b", "../a", "a/../b", "./a", "a\u{7}", String(repeating: "a", count: 256)] { #expect(!ProjectSettingsForm.isValidPath(bad), "\(bad)") }
    #expect(ProjectSettingsForm.lines(" a \n\nb\na\n") == ["a", "b"])
}

@Test func a14_theLineAboutTheFile() {
    #expect(ProjectSettingsForm.sourceText(.engine, error: "") == "No pitwall.json yet. Saving makes it.")
    #expect(ProjectSettingsForm.sourceText(.file, error: "") == "From pitwall.json.")
    #expect(ProjectSettingsForm.sourceText(.fileChanged, error: "") == "From pitwall.json, with changes that are not committed.")
    #expect(ProjectSettingsForm.sourceText(.fileBroken, error: "not JSON") == "pitwall.json cannot be read: not JSON. Fix the file to change these settings.")
    #expect(ProjectSettingsForm.sourceText(.unspecified, error: "x") == "")
}

// Card A927: the sheet became the Settings window's Projects page. The page
// shows the same form, a row at a time, and sends a row's change when its
// edit ends: the host gets the command that the sheet's "Save" sent.
@MainActor @Test func a14_thePageShowsTheFormAndSendsActions() async throws {
    var shown = project
    shown.settingsSource = .file
    let rig = A927Rig(project: shown)
    let host = try await rig.connect()
    let form = ProjectSettingsForm(project: shown)
    let window = try A927Window(source: rig.source)
    defer { window.finish() }
    let page = try window.root
    // The sheet's "From pitwall.json." is the page's line about the file, which needs no more.
    #expect(rig.content.sourceNote == nil && rig.content.project?.settingsSource == .file)
    #expect(text(page, ProjectSettingsID.name) == "ide" && text(page, ProjectSettingsID.baseBranch) == "main")
    #expect(text(page, ProjectSettingsID.copyList) == ".env*\nconfig/local.json" && text(page, ProjectSettingsID.setupCommand) == "npm install")

    #expect(type(page, ProjectSettingsID.baseBranch, "develop"))
    var typed = form
    typed.baseBranch = "develop"
    #expect(rig.actions == [.change(typed, row: ProjectSettingsID.baseBranch)])
    #expect(rig.content.value(of: .baseBranch) == "main", "the page never changes its own form: it shows what the host has")

    // The sheet's "Save": the host gets the form's command.
    try await waitUntil("the host got the command", seconds: 30) { await host.updates.count == 1 }
    #expect(await host.updates == [try typed.update().get()])

    // A form with a problem: the problem is named, and nothing can be saved. (Cards A927b and A927c: the page's
    // next change starts from the form it sent, as the host has it once saved, until the host's update comes.)
    rig.actions = []
    #expect(type(page, ProjectSettingsID.copyList, "/abs"))
    var broken = typed.asSaved()
    broken.copyList = "/abs"
    #expect(rig.actions == [.change(broken, row: ProjectSettingsID.copyList)])
    #expect(rig.content.note(of: .copyList)?.contains("/abs") == true)
    window.layout()
    let png = try window.shot("a14-settings.png")
    try png.write(to: shotsDir.appendingPathComponent("a14-settings.png"))
    #expect(inkShare(of: png, background: window.style.tokens.sheet.color()) > 0.005)
    // The next command the host gets is the next value it takes: nothing went for the problem.
    #expect(type(page, ProjectSettingsID.copyList, ".env*"))
    try await waitUntil("the host got the next command", seconds: 30) { await host.updates.count == 2 }
    #expect(await host.updates.map(\.settings.copyList) == [[".env*", "config/local.json"], [".env*"]])
    await rig.stop()
}
