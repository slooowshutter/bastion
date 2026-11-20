import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Extra tests of card A14: the edges of the form and the lists of the sheet.
// The acceptance tests are in `A14ProjectSettingsTests.swift`.

private var a14Project: PWProject {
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

@Test func a14_aPathIsCountedInUTF8Bytes() {
    // "é" takes two bytes. 127 of them plus one ASCII byte is exactly 255.
    let atLimit = String(repeating: "é", count: 127) + "a"
    #expect(atLimit.utf8.count == 255)
    #expect(ProjectSettingsForm.isValidPath(atLimit))

    let overLimit = String(repeating: "é", count: 128)
    #expect(overLimit.utf8.count == 256)
    #expect(!ProjectSettingsForm.isValidPath(overLimit))
}

@Test func a14_aBranchPrefixOf33CharactersIsAProblem() {
    var form = ProjectSettingsForm(project: a14Project)
    form.branchPrefix = String(repeating: "a", count: 32)
    if case .failure(let problem) = form.update() {
        Issue.record("32 characters are fine, got \(problem)")
    }

    form.branchPrefix = String(repeating: "a", count: 33)
    if case .failure(let problem) = form.update() {
        #expect(problem == .branchPrefix)
    } else {
        Issue.record("33 characters must be refused")
    }
}

// Card A927: on the Settings window's Projects page, where a list is one line, its items apart at the commas.
@MainActor @Test func a14_aChangeOfTheCopyListSendsTheWholeForm() throws {
    let rig = A927Rig(project: a14Project)
    let form = ProjectSettingsForm(project: a14Project)
    let window = try A927Window(source: rig.source)
    defer { window.finish() }
    let page = try window.root

    #expect(type(page, ProjectSettingsID.copyList, ".env*, secrets/key.pem"))

    var typed = form
    typed.copyList = ".env*\nsecrets/key.pem"
    #expect(rig.actions == [.change(typed, row: ProjectSettingsID.copyList)])
    #expect(rig.content.value(of: .copyList) == ".env*, config/local.json", "the page never changes its own form")
}
