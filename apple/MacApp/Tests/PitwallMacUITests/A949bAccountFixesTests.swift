import AppKit
import Foundation
import PitwallKit
import SwiftUI
import Testing

@testable import PitwallMacUI

// Card A949b: what A949's check found. The Account page on a `WorkController`
// joined to a host in memory (`A949Rig`), or on an app joined to one
// (`A949AppBench`); no window on the screen.

/// A host's refusal of `update_organization`; anything else as `A949Rig.answer`.
private let a949bRefusing: @Sendable (PWCommand) -> PWCommandResult.OneOf_Result? = { command in
    guard case .updateOrganization? = command.body else { return A949Rig.answer(command) }
    var error = PWError()
    error.code = .failedPrecondition
    error.message = "refused"
    return .error(error)
}

/// One more command on the app's link to Home Mac, and its answer: what the app sent before is with the host.
@MainActor
private func a949bDrain(_ app: AppModel) async throws {
    let connection = try #require(app.work.connection("rec-home"))
    await Task.yield()
    var probe = PWCheckGitLogin()
    probe.gitLoginID = "a949b-probe"
    _ = try await connection.run(.checkGitLogin(probe))
    await Task.yield()
}

@MainActor @Test func a949b_removingAnAccountAsksFirst() async throws {
    let rig = A949Rig(organizations: [a949Work()])
    let host = try await rig.connect()
    let window = try A949Window(source: rig.source)
    defer { window.finish() }
    // The x asks, under the row; nothing goes.
    #expect(press(try window.root, OrganizationSettingsID.accountRemove("a2")))
    window.layout()
    #expect(find(try window.root, OrganizationSettingsID.accountRemoveConfirm("a2")) != nil)
    try window.shot("a949b-remove-question-graphite.png", at: OrganizationSettingsID.account("a1"))
    // "Cancel": the question goes, nothing was sent.
    #expect(press(try window.root, OrganizationSettingsID.accountRemoveCancel("a2")))
    window.layout()
    #expect(find(try window.root, OrganizationSettingsID.accountRemoveConfirm("a2")) == nil)
    try await rig.drain()
    #expect(await A949Rig.updates(host).isEmpty && rig.actions.isEmpty)
    // "Remove": the organization without it.
    #expect(press(try window.root, OrganizationSettingsID.accountRemove("a2")))
    window.layout()
    #expect(press(try window.root, OrganizationSettingsID.accountRemoveConfirm("a2")))
    try await waitUntil("update_organization", seconds: 30) { await A949Rig.updates(host).count == 1 }
    let update = try #require(await A949Rig.updates(host).first)
    #expect(update.organization.accounts.map(\.accountID) == ["a1", "a3"])
    await rig.stop()
}

@MainActor @Test func a949b_aSlowNewLoginAnswerNeverUndoesASelectionMadeSince() async throws {
    let rig = A949Rig.two()
    _ = try await rig.connect()
    let window = try A949Window(source: rig.source)
    defer { window.finish() }
    let fitfight = OrganizationRef(hostID: "home", organizationID: "o2")
    #expect(type(try window.root, OrganizationSettingsID.newLoginName, "fitfight-bot"))
    window.layout()
    #expect(press(try window.root, OrganizationSettingsID.newLogin))
    // Before the answer comes, the owner selects another workspace.
    rig.work.show(workspaceID: "w-f1", onHost: "home")
    try await waitUntil("the answer", seconds: 30) { rig.work.organizationNotes(of: fitfight)[OrganizationSettingsID.newLogin] != nil }
    #expect(rig.work.selectedWorkspaceID == "w-f1" && rig.terminals.isEmpty && rig.broughtForward == 0, "the selection stays")
    #expect(
        rig.work.organizationNotes(of: fitfight)[OrganizationSettingsID.newLogin]
            == "The login “fitfight-bot” is made. Its terminal “GitHub login” waits among the terminals of no workspace: run gh auth login there.")
    #expect(rig.work.organizationInfoRows(of: fitfight).contains(OrganizationSettingsID.newLogin), "no problem: it says what happened")

    // The same when the page shows another organization by then (the picker).
    let other = A949Rig.two()
    _ = try await other.connect()
    let page = try A949Window(source: other.source)
    defer { page.finish() }
    #expect(type(try page.root, OrganizationSettingsID.newLoginName, "second"))
    page.layout()
    #expect(press(try page.root, OrganizationSettingsID.newLogin))
    other.source.choose(OrganizationRef(hostID: "air", organizationID: "o3"))
    try await waitUntil("the answer", seconds: 30) { other.work.organizationNotes(of: fitfight)[OrganizationSettingsID.newLogin] != nil }
    #expect(other.work.selectedWorkspaceID == "w-tie" && other.terminals.isEmpty && other.broughtForward == 0)
    // Back on Fitfight, its row says so.
    other.source.choose(fitfight)
    page.layout()
    #expect(other.content.note(OrganizationSettingsID.newLogin)?.hasPrefix("The login “second” is made.") == true)
    try page.shot("a949b-new-login-note-graphite.png", at: OrganizationSettingsID.github)
    await rig.stop()
    await other.stop()
}

/// The Usage page's row, drawn alone in a window that never comes on the screen.
@MainActor
private final class A949bUsageRow {
    let window: NSWindow

    init(source: AccountSource) throws {
        keepTheMainLoop()
        let style = StyleModel(defaults: try #require(UserDefaults(suiteName: "a949b-usage-\(UUID().uuidString)")))
        let view = NSHostingView(rootView: AccountLimitRows(model: SettingsModel(style: style), source: source).frame(width: 672).padding(24))
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 220), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        layout()
    }

    func layout() {
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        window.contentView?.layoutSubtreeIfNeeded()
    }

    var switchButton: ProjectsSwitchButton? { window.contentView.flatMap { find($0, OrganizationSettingsID.autoSwitch) as? ProjectsSwitchButton } }
}

@MainActor @Test func a949b_theUsageRowAndTheResultsForgetAVisitsNote() async throws {
    let rig = A949Rig.two()
    let host = try await rig.connect()
    await host.set(answer: a949bRefusing)
    let fitfight = OrganizationRef(hostID: "home", organizationID: "o2")
    // Usage: the host refuses the switch; its note shows on the row, and goes with the row's window.
    let usage = try A949bUsageRow(source: rig.source)
    try #require(usage.switchButton).performClick(nil)
    try await waitUntil("the refusal", seconds: 30) { rig.work.organizationNotes(of: fitfight)[OrganizationSettingsID.autoSwitch] != nil }
    usage.window.close()
    #expect(rig.work.organizationNotes(of: fitfight).isEmpty)
    // Shown again: no note of the visit before.
    let again = try A949bUsageRow(source: rig.source)
    defer { again.window.close() }
    #expect(rig.work.organizationNotes(of: fitfight).isEmpty)

    // A search's results: a refused name, then the window closes.
    let window = try A949Window(source: rig.source)
    window.model.query = "git name"
    window.layout()
    #expect(rig.source.set(.name, to: "a/b", for: fitfight))
    #expect(rig.work.organizationNotes(of: fitfight)[OrganizationSettingsID.name] != nil)
    window.finish()
    #expect(rig.work.organizationNotes(of: fitfight).isEmpty, "the results' window closed: the visit is over")
    // Results that show again start with none.
    rig.source.set(.name, to: "a/b", for: fitfight)
    let other = try A949Window(source: rig.source)
    defer { other.finish() }
    other.model.query = "name"
    other.layout()
    #expect(rig.work.organizationNotes(of: fitfight).isEmpty)
    await rig.stop()
}

@MainActor @Test func a949b_aChangeWhileTheHostIsAwaySaysSoAndReturnSendsItLater() async throws {
    let rig = A949Rig(organizations: [a949Work()])
    let host = try await rig.connect()
    let window = try A949Window(source: rig.source)
    defer { window.finish() }
    let ref = OrganizationRef(hostID: "home", organizationID: "o1")
    // The host goes away after the page was drawn: Return sends nothing, the row says why, the text stays.
    rig.connected = []
    try a949Enter(window, OrganizationSettingsID.name, "Work Ltd")
    #expect(rig.work.organizationNotes(of: ref)[OrganizationSettingsID.name] == "Home Mac is not connected, so it was not saved.")
    #expect(rig.actions.isEmpty)
    window.layout()
    #expect(text(try window.root, OrganizationSettingsID.name) == "Work Ltd")
    // A menu's change too.
    #expect(try a949Choose(window.root, OrganizationSettingsID.accountChange, "Manual"))
    #expect(rig.work.organizationNotes(of: ref)[OrganizationSettingsID.accountChange] == "Home Mac is not connected, so it was not saved.")
    try await rig.drain()
    #expect(await A949Rig.updates(host).isEmpty)
    // Back: Return sends the same text.
    rig.connected = ["home"]
    rig.work.render()
    window.layout()
    try a949Enter(window, OrganizationSettingsID.name, "Work Ltd")
    try await waitUntil("update_organization", seconds: 30) { await A949Rig.updates(host).count == 1 }
    #expect(await A949Rig.updates(host).first?.organization.name == "Work Ltd")
    #expect(rig.work.organizationNotes(of: ref)[OrganizationSettingsID.name] == nil)
    await rig.stop()
}

@MainActor @Test func a949b_thePickerKeepsEachOrganizationsErrorOnItsWay() async throws {
    let rig = A949Rig.two()
    let host = try await rig.connect()
    await host.set(answer: a949bRefusing)
    let window = try A949Window(source: rig.source)
    defer { window.finish() }
    let fitfight = OrganizationRef(hostID: "home", organizationID: "o2")
    let personal = OrganizationRef(hostID: "home", organizationID: "o1")
    // A save of Fitfight, then the picker shows Personal before the refusal comes.
    try a949Enter(window, OrganizationSettingsID.name, "Fitfight Ltd")
    rig.source.choose(personal)
    try await waitUntil("the refusal", seconds: 30) { rig.work.organizationNotes(of: fitfight)[OrganizationSettingsID.name] != nil }
    window.layout()
    #expect(rig.content.ref == personal && rig.content.note(OrganizationSettingsID.name) == nil, "not on Personal")
    // Back on Fitfight: its error shows.
    rig.source.choose(fitfight)
    window.layout()
    #expect(rig.content.note(OrganizationSettingsID.name) == "Home Mac did not save it: refused.")
    await rig.stop()
}

@MainActor @Test func a949b_theToolsAreReadOnlyWhileThePageShowsThem() async throws {
    try await withA949App { bench in
        let app = bench.app
        let fitfight = OrganizationRef(hostID: "rec-home", organizationID: "o2")
        let reads = { await bench.sent { if case .listChatTools(let list) = $0 { list.chatID } else { nil } }.count }
        app.work.send(WorkspaceListAction.organizationSettings(organizationID: "o2"))
        let window = try A949Window(source: nil, app: app)
        try await waitUntil("list_chat_tools", seconds: 30) { await reads() == 1 }
        #expect(app.organizationToolsShown == fitfight)
        // The window closes: the tools show nowhere, and nothing more is read.
        window.finish()
        #expect(app.organizationToolsShown == nil)
        try await a949bDrain(app)
        #expect(await reads() == 1)
        // Another page of a window: none shows either.
        let other = try A949Window(source: nil, app: app, page: .appearance)
        defer { other.finish() }
        other.model.page = .account
        other.layout()
        try await waitUntil("read again when shown", seconds: 30) { await reads() == 2 }
        other.model.page = .appearance
        other.layout()
        #expect(app.organizationToolsShown == nil)
    }
}

@MainActor @Test func a949b_theHostsTokenShowsNowhere() async throws {
    try await withA949App { bench in
        let app = bench.app
        app.work.send(WorkspaceListAction.organizationSettings(organizationID: "o2"))
        let window = try A949Window(source: nil, app: app)
        defer { window.finish() }
        let root = try window.root
        let source = AccountSource.of(app)
        var said = [String(describing: AccountPageContent(source).form), String(describing: AccountPageContent(source).notes)]
        said += labels(root)
        said += window.model.pageRows.map { "\($0.row.label) \($0.row.description ?? "") \($0.row.keywords)" }
        said += findAll(root, prefix: "").compactMap { $0.accessibilityLabel() }
        said.append(app.lastNotice ?? "")
        #expect(!said.contains { $0.contains(a949Token) })
        // A host's error on a row neither.
        source.set(.name, to: "a/b", for: OrganizationRef(hostID: "rec-home", organizationID: "o2"))
        #expect(!AccountPageContent(source).notes.values.contains { $0.contains(a949Token) })
    }
}

@MainActor @Test func a949b_theOrganizationRowIsFoundOnlyWithSeveralAndTheOrdinalsReadRight() throws {
    let one = A949Rig(organizations: [a949Work()])
    let window = try A949Window(source: one.source)
    defer { window.finish() }
    #expect(!window.model.pageRows.contains { $0.row.id == OrganizationSettingsID.picker }, "one organization: no picker to find")
    let two = A949Rig.two()
    let page = try A949Window(source: two.source)
    defer { page.finish() }
    #expect(page.model.pageRows.contains { $0.row.id == OrganizationSettingsID.picker })

    let places = [1, 2, 3, 4, 11, 12, 13, 21, 22, 23, 101, 111, 112].map(AccountPageContent.ordinal)
    #expect(places == ["first", "second", "third", "4th", "11th", "12th", "13th", "21st", "22nd", "23rd", "101st", "111th", "112th"])
}
