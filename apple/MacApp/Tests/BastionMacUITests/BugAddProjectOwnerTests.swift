import AppKit
import Foundation
import BastionKit
import Testing

@testable import BastionMacUI

private func ownerModel() -> AddProjectModel {
    var login = makeLogin("l1", "GitHub", account: "marc-dev")
    login.state = .loggedIn
    var model = AddProjectModel()
    model.mode = .clone
    model.machines = [HostChip(id: "home", name: "Home Mac", shortName: "Home", colorHex: "#89D185")]
    model.machineID = "home"
    model.organizations = [makeOrganization("o1", "Personal", login: "l1")]
    model.organizationID = "o1"
    model.logins = [login]
    model.loginID = "l1"
    return model
}

@MainActor @Test func bug_theOwnerBeingTypedSurvivesAChangeOfTheModel() throws {
    let sheet = AddProjectSheet(model: ownerModel())
    let window = host(sheet, size: AddProjectSheet.size)
    defer { window.close() }
    sheet.layoutSubtreeIfNeeded()
    var actions: [AddProjectAction] = []
    sheet.onAction = { actions.append($0) }

    let field = try #require(find(sheet, AddProjectID.repoOwner) as? NSTextField)
    #expect(window.makeFirstResponder(field))
    let editor = try #require(field.currentEditor() as? NSTextView)
    editor.string = "acme"
    editor.didChangeText()

    // The list of repositories lands while he types: the sheet draws again, the owner was never sent.
    var model = sheet.model
    model.reposLoading = true
    sheet.model = model
    #expect(field.stringValue == "acme" && actions.isEmpty)
}
