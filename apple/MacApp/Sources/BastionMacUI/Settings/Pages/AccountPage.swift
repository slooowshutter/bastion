import AppKit
import BastionKit
import SwiftUI

// Card A931. The Account page, the web's `AccountSection` (v11-palette.tsx 1326).
// Card A949: built. It replaces the organization's settings sheet. For one
// organization (a picker when the app knows several, the selected workspace's
// first): the person, as the organization's commits name them; its name and git
// identity; its accounts in the order of their use, each Claude account with
// its share of the 5-hour window where the app knows it, and what a chat does
// at a limit; its GitHub login; its tools, as the sheet's "Tools" tab had them;
// and where its sub-agents are now (the Agents page). Each row writes what the
// sheet wrote, checked the same way (`OrganizationForm`), through
// `WorkController`, when its edit ends. The web's "Your name" is left out: the
// app knows no name of the owner's own; the git name of each organization is
// the name that its commits carry. A4117: picking the first Claude account
// uses the checked account order instead of replacing the organization.

extension SettingsPage {
    static let account = accountPage(source: nil)

    /// The Account page on `source`; nil: the app's (`SettingsModel.app`). A test gives its own.
    static func accountPage(source: AccountSource?) -> SettingsPage {
        SettingsPage(
            id: .account, label: "Account", glyph: .user, category: "Account",
            rows: { model in
                // The rows of the organization the page shows: none while no host has one.
                guard let source = AccountSource.resolve(source, model), source.work.settingsOrganization != nil else { return [] }
                // The picker only where it is: with more than one organization.
                let several = source.work.settingsOrganizations.count > 1
                return AccountRow.allCases.filter { several || $0 != .picker }.map(\.searchRow)
            },
            view: { model in AnyView(AccountPageView(model: model, source: AccountSource.resolve(source, model))) },
            results: { model, found in
                guard let source = AccountSource.resolve(source, model) else { return AnyView(EmptyView()) }
                let ids = Set(found.map(\.id))
                return AnyView(AccountResults(model: model, source: source, work: source.work, rows: AccountRow.allCases.filter { ids.contains($0.id) }))
            })
    }
}

/// Where the Account page reads the organizations and sends their changes: the app's work, whether a host is
/// connected, the usage and the tools of the app. A test gives its own.
@MainActor
struct AccountSource: Sendable {
    let work: WorkController
    /// True when the host's connection is ready: an organization of a host that is not has its rows off.
    let isConnected: @MainActor @Sendable (String) -> Bool
    /// Where the page's actions go: the controller's `send`. A test may keep them.
    let send: @MainActor @Sendable (OrganizationSettingsAction) -> Void
    /// The usage that the page asks when it shows, for the 5-hour shares. Nil: none.
    var usage: UsageController?
    /// The share of the 5-hour window that a Claude account (by its name) has used. Nil: no reading yet.
    var fiveHour: @MainActor @Sendable (String) -> Int? = { _ in nil }
    /// The tools of an organization, at its own scope. Nil: the page shows no tools.
    var tools: @MainActor @Sendable (OrganizationRef) -> ToolsDrawerModel? = { _ in nil }
    /// The page shows the tools of this organization (it reads them again, the list of one of its chats), or no
    /// tools (nil: the page left, or its window closed). Card A949b: the app reads them again on a change of the
    /// host only while they show.
    var showTools: @MainActor @Sendable (OrganizationRef?) -> Void = { _ in }
    /// A tool's new state for an organization, as the sheet's "Tools" tab sent it.
    var setTool: @MainActor @Sendable (_ key: String, _ state: BNToolState, _ ref: OrganizationRef) -> Void = { _, _, _ in }
    /// Shows the sub-agents of the organization on the Agents page. Nil: the page has no link.
    var openAgents: (@MainActor @Sendable (OrganizationRef) -> Void)?

    init(
        work: WorkController, isConnected: @escaping @MainActor @Sendable (String) -> Bool,
        send: (@MainActor @Sendable (OrganizationSettingsAction) -> Void)? = nil
    ) {
        self.work = work
        self.isConnected = isConnected
        self.send = send ?? { [weak work] in work?.send($0) }
    }

    /// The app's: its work, a host is connected when its connection is ready (`AppModel.moveHosts`), its usage, its
    /// tools, and its Agents page.
    static func of(_ app: AppModel) -> AccountSource {
        var source = AccountSource(work: app.work) { [weak app] hostID in
            app?.moveHosts.entries.contains { $0.record.id == hostID && $0.connected } ?? false
        }
        let usage = app.usage
        source.usage = usage
        source.fiveHour = { [weak usage] name in
            guard let usage else { return nil }
            return usage.summary.sections(accounts: [UsageAccount(name: name)], now: usage.now(), timeZone: usage.timeZone).first?.meters.first?.percent
        }
        source.tools = { [weak app] in app?.organizationTools(of: $0) }
        source.showTools = { [weak app] in app?.showOrganizationTools($0) }
        source.setTool = { [weak app] key, state, ref in app?.setOrganizationTool(key, to: state, of: ref) }
        source.openAgents = { [weak app] ref in
            guard let app else { return }
            app.chat.showAgents(onHost: ref.hostID)
            app.chooseSubAgentsOrganization(ref.organizationID, onHost: ref.hostID)
        }
        return source
    }

    /// `source`, else the app of the window's model.
    static func resolve(_ source: AccountSource?, _ model: SettingsModel) -> AccountSource? {
        source ?? model.app.map(of)
    }

    /// The picker: the page shows this organization.
    func choose(_ ref: OrganizationRef) {
        send(.choose(ref))
    }

    /// A row's change of `ref`, the organization it was drawn for: the form that the page's changes start from,
    /// changed by `edit`, goes to the controller, which checks it and sends it. `quiet`: a field that left the page.
    /// Card A949b: false when it did not go, its host not connected (the row says so, unless `quiet`).
    @discardableResult
    func change(_ row: String, of ref: OrganizationRef, quiet: Bool = false, _ edit: (inout OrganizationForm) -> Void) -> Bool {
        guard var form = work.organizationForm(of: ref) else { return false }
        guard isConnected(ref.hostID) else {
            if !quiet { work.organizationNotSent(row, of: ref) }
            return false
        }
        edit(&form)
        send(.change(form, row: row, of: ref, quiet: quiet))
        return true
    }

    /// What a text row's field does when its edit ends, for the organization whose value it was editing (a text
    /// typed for one never goes to another). True when the field keeps the text it was given (it went to the host,
    /// or it was refused); false when it changed nothing, so the row shows the value again. `leaving`: the field
    /// left the page with this text; it goes quietly, to the organization it was typed for.
    @discardableResult
    func set(_ row: AccountRow, to text: String, for ref: OrganizationRef, leaving: Bool = false) -> Bool {
        guard let base = work.organizationForm(of: ref) else { return false }
        var form = base
        row.write(text, into: &form)
        let sent = change(row.id, of: ref, quiet: leaving) { row.write(text, into: &$0) }
        if leaving { return false }
        // Not sent (its host is not connected): the field keeps the text, and the row's note says why; Return sends
        // it again later.
        guard sent else { return true }
        if case .success(let after) = form.update(), case .success(let before) = base.update(), after == before { return false }
        return true
    }
}

/// The rows of the Account page, in its order: what the window's search reads and the command bar lists
/// ("Account: Git name").
enum AccountRow: String, CaseIterable, Identifiable, Sendable {
    case picker, name, gitName, gitEmail, accounts, addAccount, accountChange, continueAtReset, login, newLogin, tools, subAgents

    var id: String {
        switch self {
        case .picker: OrganizationSettingsID.picker
        case .name: OrganizationSettingsID.name
        case .gitName: OrganizationSettingsID.gitName
        case .gitEmail: OrganizationSettingsID.gitEmail
        case .accounts: OrganizationSettingsID.accounts
        case .addAccount: OrganizationSettingsID.addAccount
        case .accountChange: OrganizationSettingsID.accountChange
        case .continueAtReset: OrganizationSettingsID.continueAtReset
        case .login: OrganizationSettingsID.login
        case .newLogin: OrganizationSettingsID.newLogin
        case .tools: OrganizationSettingsID.tools
        case .subAgents: OrganizationSettingsID.subAgents
        }
    }

    var label: String {
        switch self {
        case .picker: "Organization"
        case .name: "Name"
        case .gitName: "Git name"
        case .gitEmail: "Git email"
        case .accounts: "Accounts"
        case .addAccount: "Add an account"
        case .accountChange: "Change account at a limit"
        case .continueAtReset: "Automatically restart after a limit"
        case .login: "GitHub login"
        case .newLogin: "New login"
        case .tools: "Tools"
        case .subAgents: "Sub-agents"
        }
    }

    var description: String {
        switch self {
        case .picker: "Whose settings these are. The selected workspace’s comes first."
        case .name: "How the list of workspaces names it."
        case .gitName: "The name that commits in its workspaces carry. Empty: the machine’s own git name."
        case .gitEmail: "The email that commits in its workspaces carry. Empty: the machine’s own."
        case .accounts: "The agents’ accounts, in the order chats use them."
        case .addAccount: "A chat uses it once the accounts above it are at their limit."
        case .accountChange: "Automatic: a chat at a limit goes on with the next account that has room. Manual: it waits until you choose."
        case .continueAtReset: "When every account is at its limit, a chat restarts by itself a minute after the limit resets, even a weekly one. Each chat can change it on its limit card. Off: it waits until you restart it."
        case .login: "Pull requests, reviews and checks of its projects come from it."
        case .newLogin: "Opens a terminal where you run gh auth login."
        case .tools: "What the agents of its chats may use, unless a workspace says otherwise."
        case .subAgents: "Its sub-agents are on the Agents page."
        }
    }

    var keywords: String {
        switch self {
        case .picker: "organization team company switch"
        case .name: "rename organization"
        case .gitName: "your name commit author identity user"
        case .gitEmail: "commit author identity user mail"
        case .accounts: "claude codex subscription order claude-lb account for new chats"
        case .addAccount: "new account claude codex subscription"
        case .accountChange: "switch accounts limit rate automatic manual"
        case .continueAtReset: "auto continue resume limit reset wait weekly five hour usage"
        case .login: "github gh pull request token"
        case .newLogin: "github gh auth login"
        case .tools: "mcp server permissions allow ask always"
        case .subAgents: "sub-agent subagent"
        }
    }

    /// The row as the window's search reads it.
    var searchRow: SettingsPage.Row {
        SettingsPage.Row(id: id, label: label, description: description, keywords: keywords)
    }

    /// A text row's value in `form`.
    func value(in form: OrganizationForm) -> String {
        switch self {
        case .name: form.organization.name
        case .gitName: form.organization.gitName
        case .gitEmail: form.organization.gitEmail
        default: ""
        }
    }

    /// Writes a text row's value into `form`.
    func write(_ text: String, into form: inout OrganizationForm) {
        switch self {
        case .name: form.organization.name = text
        case .gitName: form.organization.gitName = text
        case .gitEmail: form.organization.gitEmail = text
        default: break
        }
    }
}

/// What the Account page shows, read from the app's work at one moment: a plain value, so that a test reads what
/// the page draws.
@MainActor
struct AccountPageContent {
    /// An organization of the picker: its name, and "This workspace" for the selected workspace's, or its machine's
    /// name when organizations of several machines are listed.
    struct Choice: Equatable {
        let ref: OrganizationRef
        let label: String
        let note: String?
    }

    /// An account of the organization as its row shows it.
    struct Account: Equatable, Identifiable {
        let id: String
        let name: String
        /// The square's letter: a short name itself, else the first letter of its last word.
        let badge: String
        /// "Claude, used first".
        let line: String
        let isClaude: Bool
        /// The share of its 5-hour window, where the app knows it.
        let fiveHour: Int?
        let isFirst: Bool
        let isLast: Bool
    }

    let choices: [Choice]
    /// The organization shown; nil when no host has one.
    let ref: OrganizationRef?
    /// The organization as the page's changes start from it (`WorkController.organizationForm`).
    let form: OrganizationForm?
    let machine: String
    private(set) var connected: Bool
    let logins: [BNGitLogin]
    let accounts: [Account]
    /// A refused value or an error of the host, by row.
    let notes: [String: String]
    /// The rows whose note says what happened, not a problem.
    let infoRows: Set<String>
    /// The organization's tools, at its own scope. Nil: the page shows none. (Read here, with the rest: a section
    /// draws again when what it shows changed.)
    let tools: ToolsDrawerModel?

    init(_ source: AccountSource) {
        let work = source.work
        let refs = work.settingsOrganizations
        let own = work.selectedOrganization
        let several = Set(refs.map(\.hostID)).count > 1
        choices = refs.compactMap { ref in
            guard let found = work.organizationHost(of: ref) else { return nil }
            return Choice(ref: ref, label: found.organization.name, note: ref == own ? Self.thisWorkspace : several ? found.hostName : nil)
        }
        let ref = work.settingsOrganization
        let found = ref.flatMap { work.organizationHost(of: $0) }
        self.ref = found == nil ? nil : ref
        form = ref.flatMap { work.organizationForm(of: $0) }
        machine = found?.hostName ?? ""
        connected = ref.map { source.isConnected($0.hostID) } ?? false
        logins = found?.logins ?? []
        notes = ref.map { work.organizationNotes(of: $0) } ?? [:]
        infoRows = ref.map { work.organizationInfoRows(of: $0) } ?? []
        tools = found == nil ? nil : ref.flatMap { source.tools($0) }
        let list = form?.organization.accounts ?? []
        accounts = list.enumerated().map { index, account in
            let place = list[..<index].filter { $0.agent == account.agent }.count
            let isClaude = account.agent == AgentKinds.claude.id
            return Account(
                id: account.accountID, name: account.name, badge: Self.badge(account.name),
                line: "\(Self.agentName(account.agent)), used \(Self.ordinal(place + 1))", isClaude: isClaude,
                fiveHour: isClaude ? source.fiveHour(account.name) : nil, isFirst: index == 0, isLast: index == list.count - 1)
        }
    }

    static let thisWorkspace = "This workspace"

    /// The organization's name.
    var name: String { form?.organization.name ?? "" }

    /// The person, as the organization's commits name them (its git name), else as GitHub knows them (its login's
    /// account). Nil: the app knows no name.
    var person: (name: String, initial: String)? {
        let gitName = form?.organization.gitName.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let name = gitName.isEmpty ? login.flatMap { $0.state == .loggedIn && !$0.account.isEmpty ? $0.account : nil } ?? "" : gitName
        guard let first = name.first else { return nil }
        return (name, String(first).uppercased())
    }

    /// The organization's login, among the host's.
    var login: BNGitLogin? {
        guard let id = form?.organization.gitLoginID, !id.isEmpty else { return nil }
        return logins.first { $0.gitLoginID == id }
    }

    var accountChange: ChatAccounts.Change { ChatAccounts.Change(field: form?.organization.accountChange ?? "") }

    /// To-do 23: on unless the organization says "off" (empty is on).
    var continueAtReset: Bool { form?.organization.continueAtReset != "off" }

    /// The line under the title: why the rows are off. Nil: they are on.
    var problem: String? {
        guard ref != nil, !connected else { return nil }
        return "\(machine) is not connected, so these settings cannot change now."
    }

    func note(_ row: String) -> String? { notes[row] }

    // The other controls send a complete organization, including its order.
    // Keep an older form from undoing a choice while it awaits confirmation.
    func controls(locked: Bool) -> Self {
        var copy = self
        if locked { copy.connected = false }
        return copy
    }

    /// The name of the agent kind of an account, as every page names it: "Claude Code", "Codex", "ACP agent".
    static func agentName(_ agent: String) -> String {
        AgentKinds.name(ofKind: agent)
    }

    /// "first", "second", "third", then "4th", "11th", "21st", "22nd", "23rd", "101st", "111th".
    static func ordinal(_ place: Int) -> String {
        switch place {
        case 1: return "first"
        case 2: return "second"
        case 3: return "third"
        default:
            let suffix = (11...13).contains(place % 100) ? "th" : [1: "st", 2: "nd", 3: "rd"][place % 10] ?? "th"
            return "\(place)\(suffix)"
        }
    }

    /// "b" for "Claude b" and "b"; "2" for "Claude Max 2"; "C" for "Codex".
    static func badge(_ name: String) -> String {
        let words = name.split(whereSeparator: \.isWhitespace)
        guard let last = words.last else { return "?" }
        if words.count == 1, last.count > 2 { return String(last.prefix(1)).uppercased() }
        return String(last.prefix(words.count == 1 ? 2 : 1)).uppercased()
    }
}

// MARK: - The page

/// The page: the person, the picker, then the rows of the organization it shows.
private struct AccountPageView: View {
    @ObservedObject var model: SettingsModel
    let source: AccountSource?

    var body: some View {
        SettingsPane(model: model, title: "Account") {
            if let source {
                if let usage = source.usage {
                    AccountUsageFollower(usage: usage) { AccountBody(model: model, source: source, work: source.work) }
                } else {
                    AccountBody(model: model, source: source, work: source.work)
                }
            } else {
                AccountEmpty(tokens: model.tokens)
            }
        }
    }
}

/// Draws its content again when the usage changes: the 5-hour shares of the accounts.
private struct AccountUsageFollower<Content: View>: View {
    @ObservedObject var usage: UsageController
    @ViewBuilder var content: () -> Content

    var body: some View { content() }
}

private struct AccountBody: View {
    @ObservedObject var model: SettingsModel
    let source: AccountSource
    @ObservedObject var work: WorkController
    /// Grows at each close of the window: what was typed and not sent goes (the drafts below are of one visit).
    @State private var visit = 0

    var body: some View {
        let content = AccountPageContent(source)
        let tokens = model.tokens
        VStack(alignment: .leading, spacing: 0) {
            if let problem = content.problem {
                AccountProblem(text: problem, color: Color(tokens.text), tokens: tokens)
                    .padding(.bottom, SettingsMetrics.rowPadding)
                    .accessibilityIdentifier(OrganizationSettingsID.problem)
            }
            if let ref = content.ref {
                AccountSections(model: model, content: content, source: source, ref: ref, tokens: tokens)
                    // One identity for each organization and visit: what was typed for one never shows for another.
                    .id("\(ref.hostID)/\(ref.organizationID)/\(visit)")
            } else {
                AccountEmpty(tokens: tokens)
            }
        }
        .background(
            AccountWindowWatcher {
                visit += 1
                work.send(OrganizationSettingsAction.cancel)
                source.showTools(nil)
            }
        )
        // A refused value and an error of the host are of a visit: a new one starts from the host's values; the
        // usage is asked again, for the shares of now; the tools of the organization shown are read.
        .onAppear {
            work.send(OrganizationSettingsAction.cancel)
            source.usage?.show()
            source.showTools(content.ref)
        }
        .onChange(of: content.ref) { _, ref in source.showTools(ref) }
        .onDisappear { source.showTools(nil) }
    }
}

/// No organization on any host: where one comes from, drawn as a row's words.
private struct AccountEmpty: View {
    let tokens: StyleTokens

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("No organization yet")
                .foregroundStyle(Color(tokens.text))
                .text(tokens, SettingsMetrics.labelFont, leading: SettingsMetrics.labelLeading)
            Text("A machine’s projects belong to an organization. Once one is connected, its name, git identity, accounts and GitHub login show here.")
                .foregroundStyle(Color(tokens.soft))
                .fixedSize(horizontal: false, vertical: true)
                .text(tokens, SettingsMetrics.descriptionFont)
                .frame(maxWidth: SettingsMetrics.descriptionWidth, alignment: .leading)
                .padding(.top, SettingsMetrics.descriptionGap)
        }
        .padding(.vertical, SettingsMetrics.rowPadding)
    }
}

/// A line in the problem's red (or `color`).
private struct AccountProblem: View {
    let text: String
    var color = Color(ProjectsMetrics.problem)
    let tokens: StyleTokens

    var body: some View {
        Text(text)
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
            .text(tokens, SettingsMetrics.descriptionFont)
            .frame(maxWidth: SettingsMetrics.descriptionWidth, alignment: .leading)
    }
}

/// Every section of one organization, in the page's order.
private struct AccountSections: View {
    @ObservedObject var model: SettingsModel
    let content: AccountPageContent
    let source: AccountSource
    let ref: OrganizationRef
    let tokens: StyleTokens
    @State private var preference = AccountClaudeEditor()

    var body: some View {
        let content = self.content.controls(locked: preference.locked)
        VStack(alignment: .leading, spacing: 0) {
            if let person = content.person {
                AccountPerson(name: person.name, initial: person.initial, line: "\(content.name) on \(content.machine)", tokens: tokens)
            }
            if content.choices.count > 1 {
                AccountPicker(content: content, source: source, tokens: tokens)
            }
            ForEach([AccountRow.name, .gitName, .gitEmail]) { row in
                AccountTextRow(content: content, source: source, ref: ref, row: row, tokens: tokens, preference: preference)
            }
            AccountAccounts(content: content, source: source, ref: ref, tokens: tokens, heading: true, model: model, preference: preference)
            AccountChangeRow(content: content, source: source, ref: ref, tokens: tokens)
            ContinueAtResetRow(content: content, source: source, ref: ref, tokens: tokens)
            AccountGitHub(content: content, source: source, ref: ref, tokens: tokens, heading: true)
            AccountTools(content: content, source: source, ref: ref, tokens: tokens, heading: true)
            if source.openAgents != nil {
                AccountSubAgents(model: model, content: content, source: source, ref: ref, tokens: tokens, heading: true)
            }
        }
    }
}

/// The rows of a search, for the organization the page shows, which a quiet line names first.
private struct AccountResults: View {
    @ObservedObject var model: SettingsModel
    let source: AccountSource
    @ObservedObject var work: WorkController
    let rows: [AccountRow]
    @State private var preference = AccountClaudeEditor()

    var body: some View {
        let content = AccountPageContent(source).controls(locked: preference.locked)
        let tokens = model.tokens
        if let ref = content.ref {
            VStack(alignment: .leading, spacing: 0) {
                Text(Set(content.choices.map(\.ref.hostID)).count > 1 ? "For \(content.name) on \(content.machine)" : "For \(content.name)")
                    .foregroundStyle(Color(tokens.soft))
                    .text(tokens, SettingsMetrics.noteFont)
                ForEach(rows) { row in
                    switch row {
                    case .picker:
                        if content.choices.count > 1 { AccountPicker(content: content, source: source, tokens: tokens) }
                    case .name, .gitName, .gitEmail:
                        AccountTextRow(content: content, source: source, ref: ref, row: row, tokens: tokens, preference: preference)
                    case .accounts, .addAccount:
                        AccountAccounts(content: content, source: source, ref: ref, tokens: tokens, heading: false, only: row,
                                        model: model, preference: preference)
                    case .accountChange:
                        AccountChangeRow(content: content, source: source, ref: ref, tokens: tokens)
                    case .continueAtReset:
                        ContinueAtResetRow(content: content, source: source, ref: ref, tokens: tokens)
                    case .login, .newLogin:
                        AccountGitHub(content: content, source: source, ref: ref, tokens: tokens, heading: false, only: row)
                    case .tools:
                        AccountTools(content: content, source: source, ref: ref, tokens: tokens, heading: false)
                    case .subAgents:
                        if source.openAgents != nil {
                            AccountSubAgents(model: model, content: content, source: source, ref: ref, tokens: tokens, heading: false)
                        }
                    }
                }
            }
            .id("\(ref.hostID)/\(ref.organizationID)")
            // Card A949b: as the page, a visit's notes go when the results show and when their window closes.
            .background(AccountWindowWatcher { work.send(OrganizationSettingsAction.cancel) })
            .onAppear { work.send(OrganizationSettingsAction.cancel) }
        }
    }
}

// MARK: - The rows

/// The web's person: the round initial, the name, and the organization with its machine under it.
private struct AccountPerson: View {
    let name: String
    let initial: String
    let line: String
    let tokens: StyleTokens

    var body: some View {
        HStack(spacing: AccountMetrics.personSpacing) {
            AccountAvatar(initial: initial, tokens: tokens)
            VStack(alignment: .leading, spacing: 0) {
                Text(name).foregroundStyle(Color(tokens.text)).lineLimit(1).text(tokens, AccountMetrics.personFont, .medium)
                Text(line).foregroundStyle(AgentsMetrics.mute(tokens)).lineLimit(1).text(tokens, AccountMetrics.personLineFont)
            }
        }
        .padding(.bottom, AccountMetrics.personBottom)
        .accessibilityElement(children: .combine)
        .background(AccountMark(id: OrganizationSettingsID.person))
    }
}

/// A row (`SettingRow`): its name, what it does and its note on the left; its control on the right.
struct AccountRowFrame<Control: View>: View {
    let label: String
    let description: String
    let note: String?
    /// The note says what happened: in the row's quiet color, not the problem's red.
    var noteIsInfo = false
    let tokens: StyleTokens
    @ViewBuilder var control: () -> Control

    var body: some View {
        HStack(spacing: SettingsMetrics.rowSpacing) {
            VStack(alignment: .leading, spacing: 0) {
                Text(label)
                    .foregroundStyle(Color(tokens.text))
                    .text(tokens, SettingsMetrics.labelFont, leading: SettingsMetrics.labelLeading)
                Text(description)
                    .foregroundStyle(AgentsMetrics.mute(tokens))
                    .fixedSize(horizontal: false, vertical: true)
                    .text(tokens, SettingsMetrics.descriptionFont)
                    .frame(maxWidth: SettingsMetrics.descriptionWidth, alignment: .leading)
                    .padding(.top, SettingsMetrics.descriptionGap)
                if let note {
                    AccountProblem(text: note, color: noteIsInfo ? Color(tokens.text) : Color(ProjectsMetrics.problem), tokens: tokens)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            control()
        }
        .padding(.vertical, SettingsMetrics.rowPadding)
    }
}

/// The row "Organization": the picker.
private struct AccountPicker: View {
    let content: AccountPageContent
    let source: AccountSource
    let tokens: StyleTokens

    var body: some View {
        AccountRowFrame(label: AccountRow.picker.label, description: AccountRow.picker.description, note: nil, tokens: tokens) {
            ProjectMenuField(
                id: OrganizationSettingsID.picker,
                choices: content.choices.map { ProjectsMenuChoice(value: Self.value($0.ref), label: $0.label, note: $0.note) },
                value: content.ref.map(Self.value), label: AccountRow.picker.label, tokens: tokens
            ) { value in
                if let choice = content.choices.first(where: { Self.value($0.ref) == value }) { source.choose(choice.ref) }
            }
        }
    }

    /// An organization as a choice of the picker's menu.
    static func value(_ ref: OrganizationRef) -> String { "\(ref.hostID)\n\(ref.organizationID)" }
}

/// A text row: the name, the git name, the git email. It saves when its edit ends.
private struct AccountTextRow: View {
    let content: AccountPageContent
    let source: AccountSource
    let ref: OrganizationRef
    let row: AccountRow
    let tokens: StyleTokens
    let preference: AccountClaudeEditor

    var body: some View {
        let note = content.note(row.id)
        AccountRowFrame(label: row.label, description: row.description, note: note, tokens: tokens) {
            // ponytail: `ProjectsTextField` names what its text belongs to with a `ProjectSettingsRef`, a pair of IDs;
            // here the pair is the host and the organization.
            ProjectsTextField(
                id: row.id, project: ProjectSettingsRef(hostID: ref.hostID, projectID: ref.organizationID), value: content.form.map(row.value) ?? "",
                label: row.label, mono: false, multiline: false, placeholder: row == .name ? nil : "None", enabled: content.connected, note: note,
                tokens: tokens, onDirty: { preference.editing(row.id, dirty: $0) },
                onCommit: { text, owner, leaving in
                    let to = owner.map { OrganizationRef(hostID: $0.hostID, organizationID: $0.projectID) } ?? ref
                    return source.set(row, to: text, for: to, leaving: leaving)
                })
            .onDisappear { preference.editing(row.id, dirty: false) }
            .opacity(content.connected ? 1 : SettingsMetrics.offAlpha)
        }
    }
}

/// "Accounts": each account in its order, with its moves, then the row that adds one.
private struct AccountAccounts: View {
    let content: AccountPageContent
    let source: AccountSource
    let ref: OrganizationRef
    let tokens: StyleTokens
    let heading: Bool
    var only: AccountRow?
    let model: SettingsModel
    let preference: AccountClaudeEditor

    @State private var agent = "claude"
    @State private var name = ""
    /// The account whose removal is being asked about.
    @State private var removing: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if heading {
                SettingsHeading(title: AccountRow.accounts.label, tokens: tokens) {
                    Text(content.accounts.isEmpty ? "None yet" : "\(content.accounts.count) in the order chats use them")
                        .foregroundStyle(AgentsMetrics.mute(tokens))
                        .text(tokens, SettingsMetrics.noteFont)
                }
            }
            if only != .addAccount {
                if content.accounts.isEmpty {
                    Text("No account yet: chats use the agent’s own login on \(content.machine).")
                        .foregroundStyle(AgentsMetrics.mute(tokens))
                        .text(tokens, SettingsMetrics.descriptionFont)
                        .padding(.vertical, AccountMetrics.rowPadding)
                }
                ForEach(content.accounts) { account in
                    AccountAccountRow(account: account, enabled: content.connected, tokens: tokens) { move in
                        // Card A949b: a removal asks first, under the row.
                        if move == .remove {
                            removing = account.id
                            return
                        }
                        source.change(AccountRow.accounts.id, of: ref) { form in
                            guard let index = form.organization.accounts.firstIndex(where: { $0.accountID == account.id }) else { return }
                            form.moveAccount(from: index, to: index + (move == .up ? -1 : 1))
                        }
                    }
                    if removing == account.id {
                        AccountRemoveQuestion(account: account, enabled: content.connected, tokens: tokens) { remove in
                            removing = nil
                            guard remove else { return }
                            source.change(AccountRow.accounts.id, of: ref) { $0.removeAccount(id: account.id) }
                        }
                    }
                }
                if let note = content.note(AccountRow.accounts.id) {
                    AccountProblem(text: note, tokens: tokens).padding(.bottom, AccountMetrics.rowPadding)
                }
                AccountClaudePreference(model: model, work: source.work, source: source, ref: ref, editor: preference) {
                    name.isEmpty && removing == nil
                }
            }
            if only != .accounts {
                addRow
                    .onChange(of: name) { _, text in preference.editing(AccountRow.addAccount.id, dirty: !text.isEmpty) }
                    .onDisappear { preference.editing(AccountRow.addAccount.id, dirty: false) }
            }
        }
    }

    private var addRow: some View {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let can = content.connected && !trimmed.isEmpty
        let add: @MainActor () -> Void = {
            guard can else { return }
            source.change(AccountRow.addAccount.id, of: ref) { $0.addAccount(agent: agent, name: trimmed) }
            name = ""
        }
        return AccountRowFrame(
            label: AccountRow.addAccount.label, description: AccountRow.addAccount.description, note: content.note(AccountRow.addAccount.id), tokens: tokens
        ) {
            HStack(spacing: AgentsMetrics.buttonSpacing) {
                ProjectMenuField(
                    id: OrganizationSettingsID.newAccountAgent,
                    choices: AgentKinds.ids.map { ProjectsMenuChoice(value: $0, label: AccountPageContent.agentName($0)) }, value: agent,
                    label: "Agent", tokens: tokens
                ) { agent = $0 }
                .disabled(!content.connected)
                AccountDraftField(
                    id: OrganizationSettingsID.newAccountName, text: $name, placeholder: "Its name", label: "Name of the new account",
                    enabled: content.connected, tokens: tokens, onSubmit: add)
                AccountButton(id: OrganizationSettingsID.addAccount, title: "Add", enabled: can, tokens: tokens, action: add)
            }
        }
    }
}

/// A move of an account in its list.
private enum AccountMove {
    case up, down, remove
}

/// Card A949b. The question under an account before it goes: removing it is one `update_organization`, with no undo.
private struct AccountRemoveQuestion: View {
    let account: AccountPageContent.Account
    let enabled: Bool
    let tokens: StyleTokens
    let answer: @MainActor (_ remove: Bool) -> Void

    var body: some View {
        HStack(spacing: AgentsMetrics.buttonSpacing) {
            Text("Remove \(account.name)? Its chats keep their history; it can be added again.")
                .foregroundStyle(Color(tokens.text))
                .fixedSize(horizontal: false, vertical: true)
                .text(tokens, SettingsMetrics.descriptionFont)
                .frame(maxWidth: .infinity, alignment: .leading)
            AccountButton(id: OrganizationSettingsID.accountRemoveCancel(account.id), title: "Cancel", tokens: tokens) { answer(false) }
            AccountButton(
                id: OrganizationSettingsID.accountRemoveConfirm(account.id), title: "Remove", look: .destructive, label: "Remove \(account.name)",
                enabled: enabled, tokens: tokens
            ) { answer(true) }
        }
        .padding(.horizontal, AgentsMetrics.formInset)
        .padding(.vertical, AccountMetrics.rowPadding)
        .background(RoundedRectangle(cornerRadius: AgentsMetrics.formRadius).fill(Color(SettingsMetrics.white, alpha: AgentsMetrics.formAlpha)))
        .padding(.leading, AccountMetrics.badge + AccountMetrics.rowSpacing)
        .padding(.bottom, AccountMetrics.rowPadding)
    }
}

/// One account (the web's row of a Claude account): its square, its name, its agent and place; at the right the
/// share of its 5-hour window (a Claude account), then its moves.
private struct AccountAccountRow: View {
    let account: AccountPageContent.Account
    let enabled: Bool
    let tokens: StyleTokens
    let move: (AccountMove) -> Void

    var body: some View {
        HStack(spacing: AccountMetrics.rowSpacing) {
            AccountBadge(text: account.badge, tokens: tokens)
            VStack(alignment: .leading, spacing: 0) {
                Text(account.name)
                    .foregroundStyle(Color(tokens.text))
                    .lineLimit(1)
                    .text(tokens, SettingsMetrics.labelFont, leading: SettingsMetrics.labelLeading)
                Text(account.line)
                    .foregroundStyle(AgentsMetrics.mute(tokens))
                    .lineLimit(1)
                    .text(tokens, SettingsMetrics.descriptionFont, leading: AccountMetrics.lineLeading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            if account.isClaude {
                share
                    .font(tokens.ui(AccountMetrics.asideFont).monospacedDigit())
                    .lineLimit(1)
                    .fixedSize()
                    .accessibilityIdentifier(OrganizationSettingsID.accountShare(account.id))
            }
            HStack(spacing: AccountMetrics.squareSpacing) {
                AccountButton(
                    id: OrganizationSettingsID.accountUp(account.id), look: .glyph(.up), label: "Use \(account.name) sooner",
                    enabled: enabled && !account.isFirst, tokens: tokens
                ) { move(.up) }
                AccountButton(
                    id: OrganizationSettingsID.accountDown(account.id), look: .glyph(.down), label: "Use \(account.name) later",
                    enabled: enabled && !account.isLast, tokens: tokens
                ) { move(.down) }
                AccountButton(
                    id: OrganizationSettingsID.accountRemove(account.id), look: .glyph(.remove), label: "Remove \(account.name)", enabled: enabled,
                    tokens: tokens
                ) { move(.remove) }
            }
            .padding(.trailing, -AgentsMetrics.moreTuck)
        }
        .padding(.vertical, AccountMetrics.rowPadding)
        .background(AccountMark(id: OrganizationSettingsID.account(account.id)))
    }

    /// "21% of the 5-hour window"; at its limit, in amber; with no reading, quiet.
    @ViewBuilder private var share: some View {
        if let percent = account.fiveHour {
            if percent >= 100 {
                Text("At its 5-hour limit").foregroundStyle(Color(AgentsMetrics.amber))
            } else {
                Text("\(percent)% of the 5-hour window").foregroundStyle(Color(tokens.soft))
            }
        } else {
            Text("No reading yet").foregroundStyle(AgentsMetrics.mute(tokens))
        }
    }
}

/// "Change account at a limit": the organization's choice (card A36b), which the Usage page's "Switch accounts at
/// the limit" writes too.
private struct AccountChangeRow: View {
    let content: AccountPageContent
    let source: AccountSource
    let ref: OrganizationRef
    let tokens: StyleTokens

    var body: some View {
        let row = AccountRow.accountChange
        AccountRowFrame(label: row.label, description: row.description, note: content.note(row.id), tokens: tokens) {
            ProjectMenuField(
                id: row.id,
                choices: ChatAccounts.Change.allCases.map {
                    ProjectsMenuChoice(value: $0.rawValue, label: $0.title, note: $0 == .automatic ? "Next account" : "You choose")
                }, value: content.accountChange.rawValue, label: row.label, tokens: tokens
            ) { value in
                // A pick of the value that shows sends nothing.
                guard value != content.accountChange.rawValue else { return }
                source.change(row.id, of: ref) { $0.organization.accountChange = value }
            }
            .disabled(!content.connected)
            .opacity(content.connected ? 1 : SettingsMetrics.offAlpha)
        }
    }
}

/// "GitHub": the login as the sheet showed it, its state and "Check"; the menu of the host's logins; "New login".
private struct AccountGitHub: View {
    let content: AccountPageContent
    let source: AccountSource
    let ref: OrganizationRef
    let tokens: StyleTokens
    let heading: Bool
    var only: AccountRow?

    @State private var name = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if heading {
                SettingsHeading(title: "GitHub", tokens: tokens) { EmptyView() }
                    .background(AccountMark(id: OrganizationSettingsID.github))
            }
            if only != .newLogin {
                state
                loginRow
            }
            if only != .login {
                newLoginRow
            }
        }
    }

    /// The web's row: `gh`, the account, what it is for, and its state.
    private var state: some View {
        let login = content.login
        let title = login.map { $0.state == .loggedIn && !$0.account.isEmpty ? $0.account : $0.name } ?? "No GitHub login"
        let line = login.map { "The gh login “\($0.name)” of \(content.machine)" }
            ?? "Pull requests need one: choose a login of \(content.machine), or make one."
        return HStack(spacing: AccountMetrics.rowSpacing) {
            AccountBadge(text: "gh", mono: true, tokens: tokens)
            VStack(alignment: .leading, spacing: 0) {
                Text(title)
                    .foregroundStyle(Color(tokens.text))
                    .lineLimit(1)
                    .text(tokens, SettingsMetrics.labelFont, leading: SettingsMetrics.labelLeading)
                Text(line)
                    .foregroundStyle(AgentsMetrics.mute(tokens))
                    .fixedSize(horizontal: false, vertical: true)
                    .text(tokens, SettingsMetrics.descriptionFont, leading: AccountMetrics.lineLeading)
                    .frame(maxWidth: SettingsMetrics.descriptionWidth, alignment: .leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            if let login {
                HStack(spacing: AccountMetrics.dotSpacing) {
                    AccountDot(color: login.state == .loggedIn ? Color(AccountMetrics.green) : Color(AgentsMetrics.amber))
                    Text(login.state == .loggedIn ? "Connected" : "Not logged in")
                        .foregroundStyle(Color(tokens.soft))
                        .text(tokens, AccountMetrics.asideFont)
                        .fixedSize()
                }
                AccountButton(id: OrganizationSettingsID.checkLogin, title: "Check", label: "Check the login again", enabled: content.connected, tokens: tokens) {
                    source.send(.checkLogin(gitLoginID: login.gitLoginID, of: ref))
                }
            }
        }
        .padding(.vertical, AccountMetrics.rowPadding)
    }

    private var loginRow: some View {
        let row = AccountRow.login
        let choices = [ProjectsMenuChoice(value: "", label: "No login")]
            + content.logins.map { ProjectsMenuChoice(value: $0.gitLoginID, label: $0.name, note: $0.state == .loggedIn ? $0.account : "Not logged in") }
        let value = content.login?.gitLoginID ?? ""
        return AccountRowFrame(label: row.label, description: row.description, note: content.note(row.id), tokens: tokens) {
            ProjectMenuField(id: row.id, choices: choices, value: value, label: row.label, tokens: tokens) { chosen in
                source.change(row.id, of: ref) { $0.organization.gitLoginID = chosen }
            }
            .disabled(!content.connected)
            .opacity(content.connected ? 1 : SettingsMetrics.offAlpha)
        }
    }

    private var newLoginRow: some View {
        let row = AccountRow.newLogin
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let can = content.connected && !trimmed.isEmpty
        let make: @MainActor () -> Void = {
            guard can else { return }
            source.send(.newLogin(name: trimmed, of: ref))
            name = ""
        }
        return AccountRowFrame(
            label: row.label, description: "Opens a terminal on \(content.machine) where you run gh auth login.", note: content.note(row.id),
            noteIsInfo: content.infoRows.contains(row.id), tokens: tokens
        ) {
            HStack(spacing: AgentsMetrics.buttonSpacing) {
                AccountDraftField(
                    id: OrganizationSettingsID.newLoginName, text: $name, placeholder: "Its name, as “work”", label: "Name of the new login",
                    enabled: content.connected, tokens: tokens, onSubmit: make)
                AccountButton(id: OrganizationSettingsID.newLogin, title: "New login", enabled: can, tokens: tokens, action: make)
            }
        }
    }
}

/// "Sub-agents": they are on the Agents page now (card A948).
private struct AccountSubAgents: View {
    @ObservedObject var model: SettingsModel
    let content: AccountPageContent
    let source: AccountSource
    let ref: OrganizationRef
    let tokens: StyleTokens
    let heading: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if heading {
                SettingsHeading(title: AccountRow.subAgents.label, tokens: tokens) { EmptyView() }
                    .background(AccountMark(id: OrganizationSettingsID.subAgents))
            }
            AccountRowFrame(
                label: "Sub-agents of \(content.name) are on the Agents page", description: "Each organization has its own, which its chats can run.",
                note: nil, tokens: tokens
            ) {
                AccountButton(id: OrganizationSettingsID.openAgents, title: "Open Agents", label: "Open the sub-agents of \(content.name)", tokens: tokens) {
                    source.openAgents?(ref)
                    model.query = ""
                    model.page = .agents
                }
            }
        }
    }
}

// MARK: - The Usage page's "Switch accounts at the limit"

/// The web's "Limits" of the Usage page: "Switch accounts at the limit", for the organization of the selected
/// workspace, written as the Account page's "Change account at a limit" writes it. "Warn me at" is left out: the
/// app has no warning at a share of a window.
struct AccountLimitRows: View {
    @ObservedObject var model: SettingsModel
    /// Where it reads and writes; nil: the app's. A test gives its own.
    var source: AccountSource?
    /// With the heading "Limits" over it (the page), or alone (a search's result).
    var heading = true

    var body: some View {
        if let source = AccountSource.resolve(source, model) {
            AccountLimitRow(source: source, work: source.work, tokens: model.tokens, heading: heading)
        }
    }

    /// The row as the window's search reads it ("Usage: Switch accounts at the limit").
    static let searchRow = SettingsPage.Row(
        id: OrganizationSettingsID.autoSwitch, label: "Switch accounts at the limit",
        description: "When an account reaches its limit, its chats move on to the next account with room. Nothing is lost.",
        keywords: "rate limit change account automatic manual organization")
}

/// To-do 23 (CONTRACTS-6.md 9.4): "Automatically restart after a limit", a switch that sends the organization at once.
private struct ContinueAtResetRow: View {
    let content: AccountPageContent
    let source: AccountSource
    let ref: OrganizationRef
    let tokens: StyleTokens

    var body: some View {
        let row = AccountRow.continueAtReset
        AccountRowFrame(label: row.label, description: row.description, note: content.note(row.id), tokens: tokens) {
            ProjectsSwitch(id: row.id, on: content.continueAtReset, label: row.label, enabled: content.connected) { now in
                guard now != content.continueAtReset else { return }
                source.change(row.id, of: ref) { $0.organization.continueAtReset = now ? "on" : "off" }
            }
            .frame(width: SettingsMetrics.switchWidth, height: SettingsMetrics.switchHeight)
            .opacity(content.connected ? 1 : SettingsMetrics.offAlpha)
        }
    }
}

private struct AccountLimitRow: View {
    let source: AccountSource
    @ObservedObject var work: WorkController
    let tokens: StyleTokens
    let heading: Bool

    var body: some View {
        let ref = work.selectedOrganization
        let found = ref.flatMap { work.organizationHost(of: $0) }
        let form = ref.flatMap { work.organizationForm(of: $0) }
        let enabled = ref.map { source.isConnected($0.hostID) } ?? false
        let on = ChatAccounts.Change(field: form?.organization.accountChange ?? "") == .automatic
        let note = ref.flatMap { work.organizationNotes(of: $0)[OrganizationSettingsID.autoSwitch] }
        let whose =
            found.map { "For \($0.organization.name), the selected workspace’s organization, as on the Account page." }
            ?? "A setting of each organization: select a workspace to set its organization’s."
        VStack(alignment: .leading, spacing: 0) {
            if heading {
                SettingsHeading(title: "Limits", tokens: tokens) { EmptyView() }
            }
            AccountRowFrame(label: AccountLimitRows.searchRow.label, description: "\(AccountLimitRows.searchRow.description ?? "") \(whose)", note: note, tokens: tokens) {
                ProjectsSwitch(id: OrganizationSettingsID.autoSwitch, on: on, label: AccountLimitRows.searchRow.label, enabled: enabled) { now in
                    guard let ref else { return }
                    source.change(OrganizationSettingsID.autoSwitch, of: ref) {
                        $0.organization.accountChange = (now ? ChatAccounts.Change.automatic : .manual).rawValue
                    }
                }
                .frame(width: SettingsMetrics.switchWidth, height: SettingsMetrics.switchHeight)
                .opacity(enabled ? 1 : SettingsMetrics.offAlpha)
            }
            // The row's identity is its organization's: a switch never passes to another.
            .id(ref.map { "\($0.hostID)/\($0.organizationID)" } ?? "")
        }
        // Card A949b: as the Account page, a visit's notes go when the row shows and when its window closes.
        .background(AccountWindowWatcher { work.send(OrganizationSettingsAction.cancel) })
        .onAppear { work.send(OrganizationSettingsAction.cancel) }
    }
}
