import AppKit
import Foundation
import BastionKit
import SwiftUI
import Testing

@testable import BastionMacUI

// Card A949: the Settings window's Account page, which takes the place of the
// organization's settings sheet, and the Usage page's "Switch accounts at the
// limit". The page is drawn off the screen, on a `WorkController` joined to a
// host in memory (`A949Rig`), or on an app joined to one (`A949AppBench`).

// MARK: - What the page shows

@MainActor @Test func a949_thePageShowsTheOrganizationItsAccountsAndGitHubAsTheSheetDid() throws {
    let rig = A949Rig.two()
    rig.shares = ["Claude a": 21, "Claude b": 100]
    let window = try A949Window(source: rig.source)
    defer { window.finish() }
    let root = try window.root

    // The picker: the selected workspace's organization first, then each machine's, the one shown ticked.
    #expect(try a949Titles(root, OrganizationSettingsID.picker) == ["Fitfight\tThis workspace", "Personal\tHome Mac", "Personal\tMacBook Air"])
    #expect(try a949Ticked(root, OrganizationSettingsID.picker) == "Fitfight\tThis workspace")
    let content = rig.content
    #expect(content.ref == OrganizationRef(hostID: "home", organizationID: "o2") && content.machine == "Home Mac")
    // The person, as its commits name them, and the rows of the sheet.
    #expect(content.person?.name == "Ana at Fitfight" && content.person?.initial == "A")
    #expect(text(root, OrganizationSettingsID.name) == "Fitfight" && text(root, OrganizationSettingsID.gitName) == "Ana at Fitfight")
    #expect(text(root, OrganizationSettingsID.gitEmail) == "ana@example.com")
    // The accounts in their order, each with its agent and place, a Claude account with its share.
    #expect(content.accounts.map(\.line) == ["Claude Code, used first", "Claude Code, used second", "Codex, used first"])
    #expect(content.accounts.map(\.badge) == ["A", "B", "C"] && content.accounts.map(\.fiveHour) == [21, 100, nil])
    #expect(["a1", "a2", "a3"].allSatisfy { find(root, OrganizationSettingsID.account($0)) != nil })
    #expect(try a949Ticked(root, OrganizationSettingsID.accountChange)?.hasPrefix("Manual") == true)
    // GitHub's login as the sheet showed it: the host's logins, the organization's ticked; "Check" there.
    #expect(try a949Titles(root, OrganizationSettingsID.login) == ["No login", "personal\tana-lima", "work\tNot logged in"])
    #expect(try a949Ticked(root, OrganizationSettingsID.login) == "personal\tana-lima")
    #expect(content.login?.account == "ana-lima" && find(root, OrganizationSettingsID.checkLogin) != nil)
    // The link to the Agents page.
    #expect(text(root, OrganizationSettingsID.openAgents) == "Open Agents")
}

@MainActor @Test func a949_withNoGitNameThePersonIsGitHubsAccountAndWithNeitherThereIsNone() throws {
    var organization = a949Work()
    organization.gitName = ""
    let rig = A949Rig(organizations: [organization])
    #expect(rig.content.person?.name == "ana-lima")
    organization.gitLoginID = "l2"
    rig.hosts[0].work.organizations = [organization]
    #expect(rig.content.person == nil, "a login that is not logged in names no one")
    #expect(rig.content.choices.count == 1, "one organization: no picker")
    let window = try A949Window(source: rig.source)
    defer { window.finish() }
    #expect(find(try window.root, OrganizationSettingsID.picker) == nil)
}

// MARK: - Each row sends what the sheet sent

@MainActor @Test func a949_eachRowSendsWhatTheSheetSentWhenItsEditEnds() async throws {
    let rig = A949Rig(organizations: [a949Work()])
    let host = try await rig.connect()
    let window = try A949Window(source: rig.source)
    defer { window.finish() }
    var expected = a949Work()
    func sent() async -> [BNOrganization] { await A949Rig.updates(host).map(\.organization) }

    // Typing sends nothing; Return sends the form, trimmed as the sheet trimmed it.
    try a949Typing(window, OrganizationSettingsID.name, "  Work Ltd  ")
    try await rig.drain()
    #expect(await sent().isEmpty)
    try a949Enter(window, OrganizationSettingsID.name, "  Work Ltd  ")
    expected.name = "Work Ltd"
    try await waitUntil("the name", seconds: 30) { await sent().count == 1 }
    #expect(await sent().last == expected)

    // A second row before the host's update: it starts from the first one's form, which it keeps.
    try a949Enter(window, OrganizationSettingsID.gitEmail, "ana@work.example")
    expected.gitEmail = "ana@work.example"
    try await waitUntil("the git email", seconds: 30) { await sent().count == 2 }
    #expect(await sent().last == expected)

    // The menus and the buttons: each sends the organization with its one change.
    window.layout()
    #expect(try a949Choose(window.root, OrganizationSettingsID.accountChange, "Manual"))
    expected.accountChange = "manual"
    try await waitUntil("the account change", seconds: 30) { await sent().count == 3 }
    #expect(await sent().last == expected)
    window.layout()
    #expect(try a949Choose(window.root, OrganizationSettingsID.login, "work"))
    expected.gitLoginID = "l2"
    try await waitUntil("the login", seconds: 30) { await sent().count == 4 }
    #expect(await sent().last == expected)
    window.layout()
    #expect(press(try window.root, OrganizationSettingsID.accountDown("a1")))
    expected.accounts = [expected.accounts[1], expected.accounts[0], expected.accounts[2]]
    try await waitUntil("the move", seconds: 30) { await sent().count == 5 }
    #expect(await sent().last == expected)
    window.layout()
    #expect(press(try window.root, OrganizationSettingsID.accountRemove("a3")))
    window.layout()
    #expect(press(try window.root, OrganizationSettingsID.accountRemoveConfirm("a3")))
    expected.accounts.removeLast()
    try await waitUntil("the removal", seconds: 30) { await sent().count == 6 }
    #expect(await sent().last == expected)
    window.layout()
    #expect(try a949Choose(window.root, OrganizationSettingsID.newAccountAgent, "Codex"))
    window.layout()
    #expect(type(try window.root, OrganizationSettingsID.newAccountName, "Codex 2"))
    window.layout()
    #expect(press(try window.root, OrganizationSettingsID.addAccount))
    try await waitUntil("the new account", seconds: 30) { await sent().count == 7 }
    let added = try #require(await sent().last?.accounts.last)
    #expect(added.agent == "codex" && added.name == "Codex 2" && BastionID.isValid(added.accountID))
    #expect(await sent().last?.accounts.dropLast().map(\.accountID) == expected.accounts.map(\.accountID))

    // The same value written another way sends nothing.
    window.layout()
    try a949Enter(window, OrganizationSettingsID.name, "Work Ltd ")
    try await rig.drain()
    #expect(await sent().count == 7)
    await rig.stop()
}

@MainActor @Test func a949_aRefusedValueAndTheHostsErrorShowOnTheirRow() async throws {
    let rig = A949Rig(organizations: [a949Work()])
    let host = try await rig.connect()
    let window = try A949Window(source: rig.source)
    defer { window.finish() }
    let ref = OrganizationRef(hostID: "home", organizationID: "o1")

    // Refused as the sheet refused it, on its own row; nothing goes.
    try a949Enter(window, OrganizationSettingsID.name, "a/b")
    #expect(rig.work.organizationNotes(of: ref)[OrganizationSettingsID.name] == OrganizationForm.Problem.name.message)
    #expect(rig.source.set(.gitEmail, to: "ana\u{7}@example.com", for: ref))
    #expect(rig.work.organizationNotes(of: ref)[OrganizationSettingsID.gitEmail] == OrganizationForm.Problem.gitIdentity.message)
    try await rig.drain()
    #expect(await A949Rig.updates(host).isEmpty)
    try window.shot("a949-refused-graphite.png")

    // The host's refusal, on the row that sent it.
    await host.set { command in
        guard case .updateOrganization? = command.body else { return A949Rig.answer(command) }
        var error = BNError()
        error.code = .failedPrecondition
        error.message = "the organization is being moved"
        return .error(error)
    }
    try a949Enter(window, OrganizationSettingsID.gitName, "Ana")
    try await waitUntil("the host's error", seconds: 30) { rig.work.organizationNotes(of: ref)[OrganizationSettingsID.gitName] != nil }
    #expect(rig.work.organizationNotes(of: ref)[OrganizationSettingsID.gitName] == "Home Mac did not save it: the organization is being moved.")
    #expect(rig.content.form?.organization.gitName == "Ana Lima", "not saved: the next change starts from the host's values")
    try window.shot("a949-host-error-graphite.png", at: OrganizationSettingsID.gitName)

    // "New login" and "Check": their errors on their rows too.
    window.layout()
    #expect(type(try window.root, OrganizationSettingsID.newLoginName, "work"))
    window.layout()
    await host.set { _ in
        var error = BNError()
        error.code = .alreadyExists
        error.message = "a login named work exists"
        return .error(error)
    }
    #expect(press(try window.root, OrganizationSettingsID.newLogin))
    #expect(press(try window.root, OrganizationSettingsID.checkLogin))
    try await waitUntil("both errors", seconds: 30) {
        rig.work.organizationNotes(of: ref)[OrganizationSettingsID.newLogin] != nil && rig.work.organizationNotes(of: ref)[OrganizationSettingsID.login] != nil
    }
    #expect(rig.work.organizationNotes(of: ref)[OrganizationSettingsID.newLogin] == "Home Mac did not make the login: a login named work exists.")
    #expect(rig.terminals.isEmpty && rig.broughtForward == 0)
    await rig.stop()
}

@MainActor @Test func a949_aNewLoginShowsItsTerminalInTheWindowInFrontAndThePageStays() async throws {
    let rig = A949Rig(organizations: [a949Work()], selecting: true)
    _ = try await rig.connect()
    let window = try A949Window(source: rig.source)
    defer { window.finish() }
    let ref = try #require(rig.content.ref)
    #expect(type(try window.root, OrganizationSettingsID.newLoginName, "client-x"))
    window.layout()
    #expect(press(try window.root, OrganizationSettingsID.newLogin))
    try await waitUntil("the terminal of the login", seconds: 30) { rig.terminals == ["term-client-x"] }
    #expect(rig.broughtForward == 1 && rig.work.selectedWorkspaceID == nil)
    #expect(rig.content.ref == ref, "the page goes on showing the organization")
    window.layout()
    #expect(text(try window.root, OrganizationSettingsID.newLoginName) == "", "the name went with its login")
    await rig.stop()
}

// MARK: - Change account at a limit, on Account and on Usage

/// The Usage page's row, drawn alone in a window that never comes on the screen.
@MainActor
private final class A949UsageRow {
    let window: NSWindow
    let model: SettingsModel

    init(source: AccountSource) throws {
        let style = StyleModel(defaults: try #require(UserDefaults(suiteName: "a949-usage-\(UUID().uuidString)")))
        model = SettingsModel(style: style)
        let view = NSHostingView(rootView: AccountLimitRows(model: model, source: source).frame(width: 672).padding(24))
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

@MainActor @Test func a949_changeAccountAtALimitOnAccountAndUsageWritesTheSameSetting() async throws {
    let rig = A949Rig.two()
    let host = try await rig.connect()
    let fitfight = OrganizationRef(hostID: "home", organizationID: "o2")
    let usage = try A949UsageRow(source: rig.source)
    defer { usage.window.close() }

    // Usage: the selected workspace's organization, Fitfight, is on "Manual": the switch is off.
    let button = try #require(usage.switchButton)
    #expect(!button.isOn && button.isEnabled)
    button.performClick(nil)
    try await waitUntil("update_organization from Usage", seconds: 30) { await A949Rig.updates(host).count == 1 }
    let fromUsage = try #require(await A949Rig.updates(host).last)
    #expect(fromUsage.organization.organizationID == "o2" && fromUsage.organization.accountChange == "automatic")
    #expect(rig.actions.last.map { if case .change(_, OrganizationSettingsID.autoSwitch, fitfight, false) = $0 { true } else { false } } == true)
    rig.apply(fromUsage)

    // Account: the same setting, shown as Usage left it, and written back the same way.
    let window = try A949Window(source: rig.source)
    defer { window.finish() }
    #expect(try a949Ticked(window.root, OrganizationSettingsID.accountChange)?.hasPrefix("Automatic") == true)
    #expect(try a949Choose(window.root, OrganizationSettingsID.accountChange, "Manual"))
    try await waitUntil("update_organization from Account", seconds: 30) { await A949Rig.updates(host).count == 2 }
    let fromAccount = try #require(await A949Rig.updates(host).last)
    #expect(fromAccount.organization.accountChange == "manual")
    var expected = fromUsage.organization
    expected.accountChange = "manual"
    #expect(fromAccount.organization == expected, "the same organization, this one field changed")
    usage.layout()
    #expect(usage.switchButton?.isOn == false, "Usage shows what Account wrote")

    // With no workspace selected, the row says whose setting it is and stays off.
    let none = A949Rig(organizations: [a949Work()])
    let lonely = try A949UsageRow(source: none.source)
    defer { lonely.window.close() }
    #expect(lonely.switchButton?.isEnabled == false)
    await rig.stop()
}

// MARK: - The openers

@MainActor @Test func a949_everyOpenerOpensAccountWithItsOrganizationAndTheLinkOpensAgents() async throws {
    try await withA949App { bench in
        let app = bench.app
        // The heading's button in the list.
        app.work.send(WorkspaceListAction.organizationSettings(organizationID: "o2"))
        #expect(bench.opened.values == [.account])
        #expect(app.work.settingsOrganization == OrganizationRef(hostID: "rec-home", organizationID: "o2"))
        #expect(app.work.sheet == nil, "no sheet over the window")

        // The review's "Organization settings", for the workspace on the screen.
        app.work.show(workspaceID: "w-o1", onHost: "rec-home")
        app.review.openOrganizationSettings("o1")
        #expect(bench.opened.values == [.account, .account])
        #expect(app.work.settingsOrganization == OrganizationRef(hostID: "rec-home", organizationID: "o1"))

        // The page on the app shows it.
        let window = try A949Window(source: nil, app: app)
        defer { window.finish() }
        #expect(text(try window.root, OrganizationSettingsID.name) == "Personal")
        // An organization that the host does not have opens nothing.
        app.work.send(WorkspaceListAction.organizationSettings(organizationID: "o9"))
        #expect(bench.opened.values.count == 2)

        // "Open Agents": the Agents page, with this organization's sub-agents.
        #expect(press(try window.root, OrganizationSettingsID.openAgents))
        #expect(window.model.page == .agents)
        #expect(AgentsFeed.of(app).facts.subAgents?.organizationID == "o1" && AgentsFeed.of(app).facts.hostID == "rec-home")
    }
}

@MainActor @Test func a949_theToolsOfTheOrganizationAreReadAndSetAsTheSheetsToolsTabDid() async throws {
    try await withA949App { bench in
        let app = bench.app
        app.work.send(WorkspaceListAction.organizationSettings(organizationID: "o2"))
        let window = try A949Window(source: nil, app: app)
        defer { window.finish() }
        // The page reads the list of one of Fitfight's chats.
        try await waitUntil("list_chat_tools", seconds: 30) {
            await bench.sent { if case .listChatTools(let list) = $0 { list.chatID } else { nil } }.contains("c-o2")
        }
        let ref = OrganizationRef(hostID: "rec-home", organizationID: "o2")
        try await waitUntil("the tools of the chat", seconds: 30) { app.organizationTools(of: ref)?.tools.tools.contains { $0.origin == .builtIn } == true }
        window.layout()
        let model = try #require(app.organizationTools(of: ref))
        // A switch of a tool that does not ask: off for the organization, with no workspace.
        let entry = try #require(model.tools.tools.first { !$0.key.isEmpty && !$0.locked && !$0.asks && $0.state == .on && !model.unknownKeys.contains($0.key) })
        let toggle = try #require(find(try window.root, ToolsDrawerID.toggle(entry.key)) as? ProjectsSwitchButton, "\(entry.key) has a switch")
        toggle.performClick(nil)
        try await waitUntil("set_tool_state", seconds: 30) { await bench.sent { if case .setToolState(let set) = $0 { set } else { nil } }.count == 1 }
        let set = try #require(await bench.sent { if case .setToolState(let set) = $0 { set } else { nil } }.first)
        #expect(set.organizationID == "o2" && set.workspaceID.isEmpty && set.key == entry.key && set.state == .off)
        try window.shot("a949-tools-graphite.png", at: OrganizationSettingsID.tools)
    }
}

@MainActor @Test func a949_theUsagePageShowsTheSwitchForTheSelectedWorkspacesOrganization() async throws {
    try await withA949App { bench in
        let app = bench.app
        app.work.show(workspaceID: "w-o2", onHost: "rec-home")
        let window = try A949Window(source: nil, app: app, page: .usage)
        defer { window.finish() }
        let button = try #require(find(try window.root, OrganizationSettingsID.autoSwitch) as? ProjectsSwitchButton)
        #expect(button.isOn && button.isEnabled)
        try window.shot("a949-usage-limits-graphite.png", at: OrganizationSettingsID.autoSwitch)
        button.performClick(nil)
        try await waitUntil("update_organization", seconds: 30) {
            await bench.sent { if case .updateOrganization(let update) = $0 { update } else { nil } }.count == 1
        }
        let update = try #require(await bench.sent { if case .updateOrganization(let update) = $0 { update } else { nil } }.first)
        #expect(update.organization.organizationID == "o2" && update.organization.accountChange == "manual")
        // The search finds it as "Usage: Switch accounts at the limit".
        window.model.query = "switch accounts"
        #expect(window.model.results?.first { $0.page.id == .usage }?.rows.map(\.label) == ["Switch accounts at the limit"])
    }
}

// MARK: - The rule: an edit is its organization's

@MainActor @Test func a949_aFieldTypedForOneOrganizationNeverWritesAnotherThroughThePicker() async throws {
    let rig = A949Rig.two()
    let host = try await rig.connect()
    let window = try A949Window(source: rig.source)
    defer { window.finish() }
    // Typed for Fitfight, not ended; then the picker shows Personal of Home Mac. Choosing ends the edit first:
    // the text goes to Fitfight, the organization it was typed for.
    try a949Typing(window, OrganizationSettingsID.gitName, "Ana F.")
    #expect(try a949Choose(window.root, OrganizationSettingsID.picker, "Personal\tHome Mac"))
    try await waitUntil("update_organization", seconds: 30) { await A949Rig.updates(host).count == 1 }
    let update = try #require(await A949Rig.updates(host).first)
    #expect(update.organization.organizationID == "o2" && update.organization.gitName == "Ana F.")
    window.layout()
    #expect(rig.content.ref == OrganizationRef(hostID: "home", organizationID: "o1"))
    #expect(text(try window.root, OrganizationSettingsID.gitName) == "Ana Lima", "Personal's own value")
    // Then the MacBook Air's Personal: its rows, its values.
    #expect(try a949Choose(window.root, OrganizationSettingsID.picker, "Personal\tMacBook Air"))
    window.layout()
    #expect(rig.content.ref == OrganizationRef(hostID: "air", organizationID: "o3") && rig.content.machine == "MacBook Air")
    try await rig.drain()
    #expect(await A949Rig.updates(host).count == 1)
    await rig.stop()
}

@MainActor @Test func a949_aChangeOfTheSelectedWorkspaceEndsAnEditForItsOrganizationAndDropsTheRest() async throws {
    let rig = A949Rig.two()
    let host = try await rig.connect()
    let window = try A949Window(source: rig.source)
    defer { window.finish() }
    try a949Typing(window, OrganizationSettingsID.gitName, "Ana F.")
    #expect(type(try window.root, OrganizationSettingsID.newLoginName, "fitfight-bot"))
    // Another workspace, of Personal: the page shows Personal. The git name typed for Fitfight leaves the page with
    // its field: its edit ends, quietly, for Fitfight (the organization it began in); the login's name goes unsent.
    rig.work.show(workspaceID: "w-f1", onHost: "home")
    window.layout()
    #expect(rig.content.ref == OrganizationRef(hostID: "home", organizationID: "o1"))
    try await waitUntil("Fitfight's git name", seconds: 30) { await A949Rig.updates(host).count == 1 }
    let ended = try #require(await A949Rig.updates(host).first)
    #expect(ended.organization.organizationID == "o2" && ended.organization.gitName == "Ana F.")
    window.layout()
    let root = try window.root
    #expect(text(root, OrganizationSettingsID.gitName) == "Ana Lima" && text(root, OrganizationSettingsID.newLoginName) == "")
    #expect(rig.work.organizationNotes(of: OrganizationRef(hostID: "home", organizationID: "o2")).isEmpty)
    // A row's action of now is Personal's.
    #expect(try a949Choose(root, OrganizationSettingsID.accountChange, "Manual"))
    try await waitUntil("Personal's account change", seconds: 30) { await A949Rig.updates(host).count == 2 }
    let update = try #require(await A949Rig.updates(host).last)
    #expect(update.organization.organizationID == "o1" && update.organization.gitName == "Ana Lima" && update.organization.accountChange == "manual")
    #expect(!(await host.commands).contains { if case .createGitLogin? = $0.body { true } else { false } })
    await rig.stop()
}

@MainActor @Test func a949_nothingTypedSurvivesTheWindowsCloseAndAnAnswerOfThatVisitShowsNothing() async throws {
    let rig = A949Rig.two()
    let host = try await rig.connect()
    let fitfight = OrganizationRef(hostID: "home", organizationID: "o2")
    let window = try A949Window(source: rig.source)
    // A refusal of the host is coming for the name; a login's name is typed and not sent.
    await host.set { command in
        guard case .updateOrganization? = command.body else { return A949Rig.answer(command) }
        var error = BNError()
        error.code = .failedPrecondition
        error.message = "refused"
        return .error(error)
    }
    try a949Enter(window, OrganizationSettingsID.name, "Fitfight Ltd")
    #expect(type(try window.root, OrganizationSettingsID.newLoginName, "fitfight-bot"))
    // The git name typed and not ended when the window closes: it ends then, quietly, for Fitfight.
    try a949Typing(window, OrganizationSettingsID.gitName, "Ana F.")
    window.finish()
    try await waitUntil("both updates", seconds: 30) { await A949Rig.updates(host).count == 2 }
    try await rig.drain()
    let updates = await A949Rig.updates(host)
    #expect(updates.map(\.organization.organizationID) == ["o2", "o2"] && updates.last?.organization.gitName == "Ana F.")
    #expect(rig.work.organizationNotes(of: fitfight).isEmpty, "the refusal of a visit that is over shows nothing")

    // Opened again, on another organization: its values, nothing typed before.
    rig.work.openOrganizationSettings("o3", onHost: "air")
    let again = try A949Window(source: rig.source)
    defer { again.finish() }
    #expect(rig.content.ref == OrganizationRef(hostID: "air", organizationID: "o3"))
    let againRoot = try again.root
    #expect(text(againRoot, OrganizationSettingsID.newLoginName) == "" && text(againRoot, OrganizationSettingsID.gitName) == "Ana Lima")
    // And back on Fitfight: the host's values (it refused both), no note.
    rig.work.openOrganizationSettings("o2", onHost: "home")
    again.layout()
    #expect(text(try again.root, OrganizationSettingsID.name) == "Fitfight" && rig.work.organizationNotes(of: fitfight).isEmpty)
    await rig.stop()
}

@MainActor @Test func a949_aMachineThatIsNotConnectedHasItsRowsOff() throws {
    let rig = A949Rig(organizations: [a949Work()])
    rig.connected = []
    let window = try A949Window(source: rig.source)
    defer { window.finish() }
    #expect(rig.content.problem == "Home Mac is not connected, so these settings cannot change now.")
    let nameField = try a949Field(window.root, OrganizationSettingsID.name)
    #expect(!nameField.isEnabled)
    let root = try window.root
    #expect(!press(root, OrganizationSettingsID.accountDown("a1")) && !press(root, OrganizationSettingsID.checkLogin))
    #expect(!type(try window.root, OrganizationSettingsID.newLoginName, "x"))
    try window.shot("a949-offline-graphite.png")
}

// MARK: - Search, the command bar, the pictures

@MainActor @Test func a949_theSearchAndTheCommandBarFindTheRowsAsAccount() throws {
    let rig = A949Rig.two()
    let window = try A949Window(source: rig.source)
    defer { window.finish() }
    for row in AccountRow.allCases {
        window.model.query = row.label
        #expect(window.model.results?.first { $0.page.id == .account }?.rows.contains { $0.id == row.id } == true, "\(row.label)")
    }
    window.model.query = "your name"
    #expect(window.model.results?.first { $0.page.id == .account }?.rows.map(\.label) == ["Git name"])
    window.layout()
    try window.shot("a949-search-graphite.png")
    window.model.query = ""

    // The command bar lists every built page's rows as "Category: Label", read from the same rows (card A956);
    // card A949b: read here without opening the bar, whose field would take the keyboard.
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let palette = scene.controller.palette
    palette.settingsGroups = SettingsPage.groups.map { $0.map { $0.id == .account ? SettingsPage.accountPage(source: rig.source) : $0 } }
    let titles = palette.pageRows.map { "\($0.page.category): \($0.row.label)" }
    #expect(AccountRow.allCases.allSatisfy { titles.contains("Account: \($0.label)") }, "\(titles.filter { $0.hasPrefix("Account") })")
    #expect(palette.pageRows.contains { $0.page.id == .account && $0.row.id == OrganizationSettingsID.gitName })
}

@MainActor @Test func a949_thePageDrawsInThreeThemes() throws {
    let rig = A949Rig.two()
    rig.shares = ["Claude a": 21, "Claude b": 100]
    rig.tools = AppModel.organizationToolsModel(listed: try Fixture.chatTools(), servers: try Fixture.mcpServers())
    for theme in ["graphite", "cursor", "clay"] {
        let window = try A949Window(source: rig.source, theme: theme)
        defer { window.finish() }
        try window.shot("a949-account-\(theme).png")
        try window.shot("a949-accounts-\(theme).png", at: OrganizationSettingsID.account("a1"))
        try window.shot("a949-github-\(theme).png", at: OrganizationSettingsID.github)
        try window.shot("a949-tools-\(theme).png", at: OrganizationSettingsID.tools)
        try window.shot("a949-end-\(theme).png", at: OrganizationSettingsID.openAgents)
    }
    #expect(rig.toolsShown.contains(OrganizationRef(hostID: "home", organizationID: "o2")))
}
