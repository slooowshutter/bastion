import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Acceptance tests of card A12: the sheet "Add a project".

private func entry(_ token: String, _ name: String, git: Bool = false, project: Bool = false) -> PWFolderEntry {
    var e = PWFolderEntry()
    e.folderToken = token
    e.name = name
    e.isGit = git
    e.isProject = project
    return e
}

private func repo(_ name: String, project: Bool = false) -> PWRepo {
    var r = PWRepo()
    r.nameWithOwner = name
    r.isProject = project
    return r
}

private func model() -> AddProjectModel {
    var list = PWFolderList()
    list.crumbs = ["Users", "marc", "Code"]
    list.folderToken = "here"
    list.parentToken = "up"
    list.entries = [entry("t1", "alpha", git: true), entry("t2", "beta", git: true, project: true), entry("t3", "plain")]
    var m = AddProjectModel()
    m.organizations = [makeOrganization("o1", "Personal"), makeOrganization("o2", "Work")]
    m.organizationID = "o1"
    m.picker.show(list)
    m.logins = [makeLogin("l1", "personal", account: "ana"), makeLogin("l2", "work")]
    m.repos = [repo("acme/alpha"), repo("acme/Beta", project: true), repo("other/gamma")]
    return m
}

@Test func a12_thePickerTakesAnAnswerOfTheHost() {
    var picker = FolderPickerState()
    picker.loading = true
    picker.error = "old"
    picker.selectedToken = "x"
    #expect(picker.pathText == "/")
    let m = model()
    picker.show({
        var list = PWFolderList()
        list.crumbs = ["Users", "marc"]
        list.folderToken = "home"
        return list
    }())
    #expect(picker.pathText == "/Users/marc" && picker.folderToken == "home" && picker.parentToken.isEmpty)
    #expect(!picker.loading && picker.error == nil && picker.selectedToken == nil && picker.entries.isEmpty)
    #expect(m.picker.pathText == "/Users/marc/Code" && m.picker.entries.count == 3)
}

@Test func a12_whatTheConfirmButtonSends() {
    var m = model()
    #expect(AddProjectMode.allCases.map(\.title) == ["Open a folder", "Clone from GitHub", "New project"])
    // Open: the folder that is listed, or the entry that is selected.
    #expect(m.request == .open(folderToken: "here", organizationID: "o1") && m.confirmTitle == "Open")
    m.picker.selectedToken = "t3"
    #expect(m.request == .open(folderToken: "t3", organizationID: "o1"))
    m.picker.selectedToken = "t2"
    #expect(m.request == nil, "that folder is a project already")
    m.picker = FolderPickerState()
    #expect(m.request == nil, "nothing is listed yet")

    // Clone: a login that works and a repository that is not a project yet.
    m = model()
    m.mode = .clone
    #expect(m.request == nil && m.confirmTitle == "Clone")
    m.loginID = "l1"
    m.selectedRepo = "acme/alpha"
    m.organizationID = "o2"
    #expect(m.request == .clone(gitLoginID: "l1", repo: "acme/alpha", organizationID: "o2"))
    m.selectedRepo = "acme/Beta"
    #expect(m.request == nil)
    m.selectedRepo = "acme/alpha"
    m.loginID = "l2"
    #expect(m.request == nil, "the login is not logged in")
    m.repoFilter = "ACME"
    #expect(m.visibleRepos.map(\.nameWithOwner) == ["acme/alpha", "acme/Beta"])
    m.repoFilter = ""
    #expect(m.visibleRepos.count == 3)

    // Create: a valid name, and a login only when it works.
    m = model()
    m.mode = .create
    #expect(m.request == nil && m.confirmTitle == "Create")
    m.newName = "my-app"
    #expect(m.request == .create(name: "my-app", gitLoginID: "", isPrivate: true, organizationID: "o1"))
    m.loginID = "l1"
    m.isPrivate = false
    #expect(m.request == .create(name: "my-app", gitLoginID: "l1", isPrivate: false, organizationID: "o1"))
    m.loginID = "l2"
    #expect(m.request == nil)
    m.loginID = ""
    m.busy = true
    #expect(m.request == nil, "never while the host works")

    for good in ["a", "my-app", "App_2.0", String(repeating: "a", count: 64)] { #expect(AddProjectModel.isValidFolderName(good), "\(good)") }
    for bad in ["", ".", "..", ".hidden", "-x", "a b", "a/b", "naïve", String(repeating: "a", count: 65)] { #expect(!AddProjectModel.isValidFolderName(bad), "\(bad)") }
}

@MainActor @Test func a12_theSheetShowsEachWayAndSendsActions() throws {
    var m = model()
    let sheet = AddProjectSheet(model: m)
    _ = host(sheet, size: AddProjectSheet.size)
    var actions: [AddProjectAction] = []
    sheet.onAction = { actions.append($0) }

    // Open a folder.
    #expect(text(sheet, AddProjectID.path) == "/Users/marc/Code")
    #expect(labels(sheet).contains("alpha") && labels(sheet).contains("plain"))
    #expect(press(sheet, AddProjectID.folder("t1")) && press(sheet, AddProjectID.up) && press(sheet, AddProjectID.mode(.clone)))
    #expect(press(sheet, AddProjectID.confirm) && press(sheet, AddProjectID.cancel))
    #expect(actions == [.selectFolder(token: "t1"), .listFolder(token: "up"), .setMode(.clone), .confirm(.open(folderToken: "here", organizationID: "o1")), .cancel])
    #expect(sheet.model == m, "the sheet never changes its own model")
    try Snapshotter.png(of: sheet, size: AddProjectSheet.size).write(to: shotsDir.appendingPathComponent("a12-open.png"))

    // Clone.
    m.mode = .clone
    m.loginID = "l1"
    sheet.model = m
    sheet.layoutSubtreeIfNeeded()
    actions = []
    #expect(labels(sheet).contains("acme/alpha") && find(sheet, AddProjectID.folder("t1")) == nil)
    #expect(press(sheet, AddProjectID.repo("other/gamma")))
    #expect(!press(sheet, AddProjectID.confirm), "no repository is selected: the button is off")
    #expect(type(sheet, AddProjectID.repoOwner, "acme-corp"))
    #expect(actions == [.selectRepo("other/gamma"), .setRepoOwner("acme-corp")])
    try Snapshotter.png(of: sheet, size: AddProjectSheet.size).write(to: shotsDir.appendingPathComponent("a12-clone.png"))

    // New project, with an error of the host.
    m.mode = .create
    m.newName = "my-app"
    m.error = "The folder exists already"
    sheet.model = m
    sheet.layoutSubtreeIfNeeded()
    actions = []
    #expect(text(sheet, AddProjectID.newName) == "my-app" && text(sheet, AddProjectID.error) == "The folder exists already")
    #expect(type(sheet, AddProjectID.newName, "other") && press(sheet, AddProjectID.isPrivate) && press(sheet, AddProjectID.confirm))
    #expect(actions == [.setNewName("other"), .setPrivate(false), .confirm(.create(name: "my-app", gitLoginID: "l1", isPrivate: true, organizationID: "o1"))])
    let png = try Snapshotter.png(of: sheet, size: AddProjectSheet.size)
    try png.write(to: shotsDir.appendingPathComponent("a12-create.png"))
    #expect(inkShare(of: png, background: Theme.Color.surface) > 0.005)

    // While the host works, nothing can be confirmed.
    m.busy = true
    sheet.model = m
    #expect(!press(sheet, AddProjectID.confirm))
}
