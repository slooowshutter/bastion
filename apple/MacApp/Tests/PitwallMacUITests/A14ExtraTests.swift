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

@MainActor @Test func a14_aChangeOfTheCopyListSendsTheWholeForm() throws {
    let form = ProjectSettingsForm(project: a14Project)
    let sheet = ProjectSettingsSheet(form: form, organizations: [makeOrganization("o1", "Personal")], sourceText: "")
    _ = host(sheet, size: ProjectSettingsSheet.size)
    var actions: [ProjectSettingsAction] = []
    sheet.onAction = { actions.append($0) }

    let list = try #require(find(sheet, ProjectSettingsID.copyList) as? NSTextView)
    list.string = ".env*\nsecrets/key.pem"
    list.didChangeText()

    var typed = form
    typed.copyList = ".env*\nsecrets/key.pem"
    #expect(actions == [.change(typed)])
    #expect(sheet.form == form, "the sheet never changes its own form")
}
