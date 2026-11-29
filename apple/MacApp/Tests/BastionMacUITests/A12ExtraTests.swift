import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

// Extra tests of card A12: the folder picker at its edges. The acceptance
// tests are in `A12AddProjectTests.swift`.

private func a12Entry(_ token: String, _ name: String, git: Bool = false, project: Bool = false) -> BNFolderEntry {
    var e = BNFolderEntry()
    e.folderToken = token
    e.name = name
    e.isGit = git
    e.isProject = project
    return e
}

@MainActor
private func a12Sheet(_ model: AddProjectModel) -> AddProjectSheet {
    let sheet = AddProjectSheet(model: model)
    _ = host(sheet, size: AddProjectSheet.size)
    return sheet
}

@MainActor
private func a12FirstScrollView(in root: NSView) -> NSScrollView? {
    if let scroll = root as? NSScrollView { return scroll }
    for child in root.subviews {
        if let hit = a12FirstScrollView(in: child) { return hit }
    }
    return nil
}

@MainActor @Test func a12_aPickerWithAnErrorShowsTheErrorAndNoEntries() throws {
    var model = AddProjectModel()
    model.picker.error = "The folder cannot be read"
    model.picker.entries = []
    let sheet = a12Sheet(model)

    #expect(text(sheet, AddProjectID.error) == "The folder cannot be read")
    #expect(findAll(sheet, prefix: "add.folder.").isEmpty, "an error shows no entries")
    #expect(!press(sheet, AddProjectID.confirm), "nothing can be confirmed")
}

@MainActor @Test func a12_threeHundredFoldersLayOutAndScroll() throws {
    var list = BNFolderList()
    list.crumbs = ["Users", "marc"]
    list.folderToken = "here"
    list.entries = (0..<300).map { a12Entry("t\($0)", "folder-\($0)") }
    var model = AddProjectModel()
    model.picker.show(list)

    let sheet = a12Sheet(model)
    #expect(findAll(sheet, prefix: "add.folder.").count == 300)

    let scroll = try #require(a12FirstScrollView(in: sheet))
    let document = try #require(scroll.documentView)
    #expect(document.frame.height > scroll.contentSize.height, "the list is taller than its window")
    #expect(find(sheet, AddProjectID.folder("t0")) != nil)
    #expect(find(sheet, AddProjectID.folder("t299")) != nil)
}

@MainActor @Test func a12_aProjectEntryIsShownAddedAndNeverConfirmed() throws {
    var list = BNFolderList()
    list.folderToken = "here"
    list.entries = [a12Entry("t1", "alpha"), a12Entry("t2", "beta", project: true)]
    var model = AddProjectModel()
    model.picker.show(list)

    let sheet = a12Sheet(model)
    #expect(labels(sheet).contains("added"), "a project entry is marked")
    #expect(find(sheet, AddProjectID.folder("t2")) != nil)

    // The project entry cannot be the selection that is confirmed.
    var actions: [AddProjectAction] = []
    sheet.onAction = { actions.append($0) }
    #expect(press(sheet, AddProjectID.folder("t2")))
    #expect(actions == [.selectFolder(token: "t2")])

    model.picker.selectedToken = "t2"
    sheet.model = model
    #expect(sheet.model.request == nil)
    #expect(!press(sheet, AddProjectID.confirm), "the project entry cannot be confirmed")

    model.picker.selectedToken = "t1"
    sheet.model = model
    #expect(sheet.model.request == .open(folderToken: "t1", organizationID: ""))
    #expect(press(sheet, AddProjectID.confirm))
}
