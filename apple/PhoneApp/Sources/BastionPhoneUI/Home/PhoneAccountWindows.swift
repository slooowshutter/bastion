import BastionKit
import SwiftUI

private typealias C = PhoneTheme.Color
private typealias H = PhoneTheme.Home
private typealias M = PhoneTheme.Metric

/// Home and Settings can pass the selected record into the next sheet without storing a preference.
private struct PhoneUsageMachineKey: EnvironmentKey {
    static let defaultValue: Binding<String?>? = nil
}

extension EnvironmentValues {
    var phoneUsageMachine: Binding<String?>? {
        get { self[PhoneUsageMachineKey.self] }
        set { self[PhoneUsageMachineKey.self] = newValue }
    }
}

extension PhoneUsageSource {
    /// Connections supply an epoch and a session generation. An offline picture has neither.
    @MainActor func currentLimits(on recordID: String) -> Bool {
        guard now.timeIntervalSince1970 > 0, now < .distantFuture else { return false }
        guard let connectionID else { return homeLimits == nil }
        guard let verified = homeLimits, let epoch = verified.id.epoch else { return false }
        let machine = verified.id.machine
        return machine.recordID.utf8.elementsEqual(recordID.utf8) && machine.connection == connectionID && !machine.hostID.isEmpty
            && machine.epoch == epoch && verified.current()
    }

    /// Agent IDs name registry entries. The limit history instead keys each alias by agent kind,
    /// without its organization. An alias shared by two Claude accounts is ambiguous.
    static func activeClaude(in work: WorkState, chatID: String) -> String? {
        // Find collisions using Swift equality, then verify the exact spelling on the wire.
        func exact<Row>(_ rows: [Row], _ key: KeyPath<Row, String>, _ id: String) -> Row? {
            guard !id.isEmpty else { return nil }
            let matches = rows.filter { $0[keyPath: key] == id }
            guard matches.count == 1, let row = matches.first, row[keyPath: key].utf8.elementsEqual(id.utf8) else { return nil }
            return row
        }
        guard let chat = exact(work.chats, \.chatID, chatID),
              let space = exact(work.workspaces, \.workspaceID, chat.workspaceID),
              let project = exact(work.projects, \.projectID, space.projectID) else { return nil }
        let id = AgentKinds.orClaude(chat.agent)
        if id != AgentKinds.claude.builtInID || work.agents.contains(where: { $0.agentID == id }) {
            guard let agent = exact(work.agents, \.agentID, id), agent.kind == .claude, !agent.hasModelProvider else { return nil }
        }
        return uniquelyOwnedClaude(chat.account, in: work, organization: project.organizationID) ? chat.account : nil
    }

    static func uniquelyOwnedClaude(_ name: String, in work: WorkState, organization: String) -> Bool {
        guard !organization.isEmpty, let owner = usageOwner(name, in: work.organizations) else { return false }
        return owner.organizationID.utf8.elementsEqual(organization.utf8)
    }

    /// The same aliases as checkedAccounts, including legacy accounts without an ID or agent.
    fileprivate static func usageOwner(_ name: String, in organizations: [BNOrganization]) -> BNOrganization? {
        guard OrganizationAccounts.display(name) == name else { return nil }
        let alias = name.lowercased()
        var match: (BNOrganization, BNAgentAccount)?
        for org in organizations {
            for account in org.accounts where AgentKinds.orClaude(account.agent) == AgentKinds.claude.id
                && account.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == alias {
                guard match == nil, account.name.utf8.elementsEqual(name.utf8) else { return nil }
                match = (org, account)
            }
        }
        guard let (owner, account) = match,
              organizations.count(where: { $0.organizationID == owner.organizationID }) == 1,
              account.accountID.isEmpty || organizations.flatMap(\.accounts).count(where: { $0.accountID == account.accountID }) == 1
        else { return nil }
        return owner
    }
}

enum PhoneAccountWindow: String, CaseIterable {
    case five = "session"
    case week = "weekly_all"

    var title: String { self == .five ? "5 hours" : "Week" }
}

extension PhoneHomeUsageAccount {
    /// Configured accounts remain visible even if the Mac has never reported either window.
    /// A vendor-specific weekly window never stands in for the all-model week.
    static func claudeRows(_ report: PhoneUsageReport, organizations: [BNOrganization], source: PhoneUsageSource? = nil) -> [Self] {
        let kind = AgentKinds.claude.id
        let accounts = PhoneUsageWarning.checkedAccounts(report, organizations: organizations, source: source)
            .filter { $0.id.kind == kind }
        var rows = Dictionary(grouping: accounts, by: \.id.name)
        let configured = organizations.flatMap(\.accounts).filter { AgentKinds.orClaude($0.agent) == kind }
        let names = configured.map(\.name) + accounts.map(\.id.name)
        return names.compactMap { name in
            guard let row = rows.removeValue(forKey: name)?.first else { return nil }
            let windows = PhoneAccountWindow.allCases.map { window in
                let reading = row.organization == nil ? nil : row.reading(window.rawValue)
                return reading ??
                    PhoneUsageReport.Limit(
                        id: .init(kind: kind, account: name, name: window.rawValue), percent: nil, reset: nil, expired: false)
            }
            return Self(id: row.id, title: row.organization == nil ? row.title : name,
                        organization: row.organization, windows: windows, usageNote: row.usageNote)
        }
    }

    private func matches(_ window: PhoneUsageReport.Limit) -> Bool {
        guard window.id.kind == id.kind, window.id.account.utf8.elementsEqual(id.name.utf8) else { return false }
        guard let point = window.point else { return true }
        return point.kind == id.kind && point.account.utf8.elementsEqual(id.name.utf8)
    }

    private func reading(_ name: String) -> PhoneUsageReport.Limit? {
        let limits = windows.filter { $0.id.name == name }
        guard limits.count == 1, let limit = limits.first, matches(limit) else { return nil }
        return limit
    }

    func matchedAllowance(for name: String, now: Date) -> PhoneUsageWarning? {
        guard organization != nil, usageNote == nil, let window = reading(name) else { return nil }
        return PhoneUsageWarning(window, now: now)
    }

    func warns(_ choice: PhoneAccountWindow, now: Date) -> Bool {
        guard id.kind == AgentKinds.claude.id,
              let allowance = matchedAllowance(for: choice.rawValue, now: now) else { return false }
        if case .remaining = allowance { return false }
        return true
    }

    func windows(first choice: PhoneAccountWindow) -> [PhoneUsageReport.Limit] {
        var ordered = windows.filter(matches)
        guard let index = ordered.firstIndex(where: { $0.id.name == choice.rawValue }), index != 0 else { return ordered }
        ordered.insert(ordered.remove(at: index), at: 0)
        return ordered
    }
}

/// A single local choice changes the emphasis on every account, never the limits request.
extension PhoneHomeUsageAccount {
    /// A reported account is not proof of the active login. Only the chat can supply that badge.
    static func highlightedSession(_ accounts: [Self], host: PhoneUsageSource) -> PhoneUsageReport.Window? {
        let candidates = accounts.filter { account in
            account.id.kind == AgentKinds.claude.id && (host.activeClaude.map { account.id.name == $0 } ?? true)
        }
        guard candidates.count == 1, let account = candidates.first, account.usageNote == nil,
              host.activeClaude?.utf8.elementsEqual(account.id.name.utf8) != false,
              let owner = PhoneUsageSource.usageOwner(account.id.name, in: host.organizations),
              account.organization?.utf8.elementsEqual(owner.name.utf8) == true else { return nil }
        return account.reading(PhoneAccountWindow.five.rawValue)?.id
    }
}

/// The summary and the account rows expire on the same host clock, without polling.
struct PhoneAccountTimeline<Content: View>: View {
    let accounts: [PhoneHomeUsageAccount]
    let now: Date
    @ViewBuilder let content: (Date) -> Content

    var body: some View {
        let local = Date()
        let offset = now.timeIntervalSince(local)
        let resets = accounts.flatMap(\.windows).compactMap(\.reset)
            .filter { $0 > now }.map { $0.addingTimeInterval(-offset) }.sorted()
        TimelineView(.explicit([local] + resets)) { time in
            content(time.date.addingTimeInterval(offset))
        }
    }
}

struct PhoneAccountWindows: View {
    let accounts: [PhoneHomeUsageAccount]
    let host: PhoneUsageSource
    let scope: String
    @Binding var choice: PhoneAccountWindow
    var settings: (@MainActor () -> Void)? = nil
    var priority: (picker: PhoneAccountPicker, recordID: String)?
    var modeAvailable: (@MainActor () -> Bool)?
    var showAllowances = false
    var splitRevision: UUID?
    @Environment(\.locale) private var locale
    @Environment(\.timeZone) private var zone
    @Environment(\.scenePhase) private var phase
    @State private var confirmation: PhoneAccountPicker.Confirmation?
    @State private var action: Task<Void, Never>?
    @State private var activePicker: PhoneAccountPicker?

    // Usage already discarded unmatched owners and conflicting windows.
    // A change in restart policy invalidates cost splits, but not the clock.
    func resetNow(at local: Date = Date()) -> Date? {
        guard showAllowances, let source = host.split, let epoch = source.id.epoch,
              let models = host.models, source.id == models.id, models.current(),
              source.id.machine.connection == host.connectionID,
              let turns = host.turns, turns.link.source == source.id.machine, turns.link.epoch == epoch,
              let clock = turns.turnClock?()?.host, clock.recordID.utf8.elementsEqual(source.id.machine.recordID.utf8),
              source.current()?.work.organizations == host.organizations else { return nil }
        let time = clock.now(at: local)
        guard time >= host.now, time.timeIntervalSince1970 > 0, time < .distantFuture else { return nil }
        return time
    }

    // Account preference order stays authoritative in Settings. On Home,
    // keep the same account in front when switching between windows.
    var display: (rows: [PhoneHomeUsageAccount], highlighted: PhoneUsageReport.Window?) {
        guard settings != nil, let session = PhoneHomeUsageAccount.highlightedSession(accounts, host: host),
              let index = accounts.firstIndex(where: { $0.id.kind == session.kind && $0.id.name == session.account })
        else { return (accounts, nil) }
        var rows = accounts
        if index != rows.startIndex { rows.insert(rows.remove(at: index), at: 0) }
        return (rows, choice == .five ? session : nil)
    }

    var body: some View {
        let (rows, highlighted) = display
        VStack(alignment: .leading, spacing: H.gap) {
            if accounts.contains(where: { $0.windows.contains { PhoneAccountWindow(rawValue: $0.id.name) != nil } }) {
                selector
            }
            if let priority, let message = priority.picker.message(on: priority.recordID) {
                Text(verbatim: message).phoneFont(H.rowSize).foregroundStyle(C.text)
                    .accessibilityIdentifier(scope + ".message")
            }
            PhoneAccountTimeline(accounts: accounts, now: resetNow() ?? host.now) { now in
                VStack(alignment: .leading, spacing: H.gap) {
                    ForEach(rows) { account in
                        let openSettings = accountAction(account, highlighted: highlighted, now: now)
                        PhoneHairline()
                        heading(account, openSettings: openSettings)
                        if let note = account.usageNote {
                            Text(verbatim: note).phoneFont(H.detailSize).foregroundStyle(C.soft)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityLabel(Text(verbatim: account.title + ", " + note))
                                .accessibilityIdentifier("usage.accounts.note")
                        }
                        if account.id.kind == AgentKinds.claude.id,
                           let priority, let order = priority.picker.option(account.id.name, on: priority.recordID),
                           order.owner.name == account.organization, order.identity.connection == host.connectionID,
                           ClaudePreference(account.id.name, in: host.organizations) == order.preference {
                            priorityRow(order, picker: priority.picker, warning: showAllowances && account.warns(choice, now: now))
                        }
                        ForEach(account.windows(first: choice)) { limit in
                            let meter = PhoneHomeUsageMeter(
                                limit: limit, now: now,
                                prominent: limit.id.name == choice.rawValue, scope: scope,
                                settings: openSettings,
                                allowance: showAllowances ? PhoneUsageWarning(limit, now: now)
                                    : settings == nil ? nil : account.matchedAllowance(for: limit.id.name, now: now))
                            if showAllowances, account.organization != nil,
                               meter.allowance != nil, limit.point != nil {
                                TimelineView(.everyMinute) { _ in
                                    meter.updatingReset(at: resetNow(), locale: locale, zone: zone)
                                }
                            } else {
                                meter
                            }
                            if let revision = splitRevision, let source = host.split,
                               limit.id.name == choice.rawValue, account.usageNote == nil, account.organization != nil,
                               let target = source.target(limit, revision: revision, now: now) {
                                PhoneUsageSplit(source: source, target: target)
                            }
                        }
                    }
                }
            }
        }
        .alert("Try this account first?", isPresented: Binding(
            get: { confirmation != nil }, set: { if !$0 { confirmation = nil } }),
            presenting: confirmation
        ) { decision in
            Button("Use first") {
                guard let priority, decision.order.identity.recordID == priority.recordID, action == nil else { return }
                action = Task {
                    defer { action = nil }
                    await priority.picker.confirm(decision)
                }
            }
            Button("Cancel", role: .cancel) { priority?.picker.cancel() }
        } message: { decision in
            Text(verbatim: decision.order.explanation)
        }
        .onChange(of: host.organizations) { _, _ in
            priority?.picker.clearMode()
            if confirmation != nil { priority?.picker.cancel() }
            confirmation = nil
            priority?.picker.updated()
        }
        .onChange(of: priority?.picker.live) { _, live in
            if confirmation?.order != live { confirmation = nil }
            priority?.picker.updated()
        }
        .onChange(of: priority?.recordID) { _, _ in leave() }
        .onChange(of: phase) { _, phase in if phase == .background { leave() } }
        .onDisappear { leave() }
    }

    private func leave() {
        confirmation = nil
        action?.cancel()
        (activePicker ?? priority?.picker)?.cancel()
        activePicker = nil
    }

    private func accountAction(
        _ account: PhoneHomeUsageAccount, highlighted: PhoneUsageReport.Window?, now: Date
    ) -> (@MainActor () -> Void)? {
        guard let highlighted, highlighted.kind == account.id.kind,
              highlighted.account.utf8.elementsEqual(account.id.name.utf8),
              account.matchedAllowance(for: highlighted.name, now: now) != nil else { return nil }
        return settings
    }

    @ViewBuilder private func heading(_ account: PhoneHomeUsageAccount, openSettings: (@MainActor () -> Void)?) -> some View {
        let name = ViewThatFits(in: .horizontal) {
            HStack(spacing: H.gap) { title(account) }
            VStack(alignment: .leading) { title(account) }
        }
        .accessibilityElement(children: .combine)
        if let openSettings {
            Button(action: openSettings) {
                HStack(spacing: H.gap) {
                    name
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").phoneFont(H.detailSize, .medium)
                        .foregroundStyle(C.soft).accessibilityHidden(true)
                }
                .frame(minHeight: M.tap)
                .contentShape(Rectangle())
            }
            .buttonStyle(PhonePlainStyle())
            .accessibilityHint("Opens Settings on this Mac’s accounts")
            .accessibilityIdentifier(scope + ".account")
        } else {
            name
        }
    }

    @ViewBuilder private func priorityRow(_ order: PhoneAccountOrder, picker: PhoneAccountPicker, warning: Bool) -> some View {
        if order.first {
            Label("First in account order", systemImage: "checkmark")
                .phoneFont(H.detailSize, .semibold).foregroundStyle(C.accent)
                .accessibilityLabel(Text(verbatim: "\(order.account.name), first in account order for \(order.owner.name)"))
                .accessibilityIdentifier(scope + ".first")
            if let text = picker.success(for: order) {
                Text(verbatim: text).phoneFont(H.detailSize).foregroundStyle(C.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier(scope + ".confirmed")
                    .onAppear { AccessibilityNotification.Announcement(text).post() }
            }
            if let modeAvailable, modeAvailable(), let target = picker.modeTarget(order) {
                PhoneClaudeMode(picker: picker, order: order, target: target,
                                scope: scope + ".mode", visible: modeAvailable)
            }
        } else {
            Button {
                guard action == nil else { return }
                activePicker = picker
                action = Task {
                    defer { action = nil }
                    confirmation = await picker.prepare(order)
                }
            } label: {
                Text("Use first for new chats").phoneFont(H.rowSize, .medium)
                    .foregroundStyle(warning ? C.bg : C.accent)
                    .padding(.horizontal, warning ? H.gap : 0)
                    .frame(minHeight: M.tap)
                    .background(warning ? C.text : Color.clear, in: RoundedRectangle(cornerRadius: M.cardRadius))
            }
            .disabled(picker.busy || action != nil)
            .accessibilityLabel(Text(verbatim: "Use \(order.account.name) first for new chats in \(order.owner.name)"))
            .accessibilityIdentifier(scope + ".pick")
        }
    }

    private var selector: some View {
        HStack(spacing: 0) {
            ForEach(PhoneAccountWindow.allCases, id: \.self) { window in
                let selected = choice == window
                Button { choice = window } label: {
                    Text(window.title).phoneFont(H.rowSize, .medium)
                        .foregroundStyle(selected ? C.text : C.soft)
                        .frame(maxWidth: .infinity, minHeight: M.tap)
                        .background(RoundedRectangle(cornerRadius: M.cardRadius).fill(selected ? C.surface : .clear))
                        .contentShape(Rectangle())
                }
                .accessibilityIdentifier(scope + "." + window.rawValue)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .background(RoundedRectangle(cornerRadius: M.cardRadius).fill(C.sunk))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Show first")
    }

    @ViewBuilder private func title(_ account: PhoneHomeUsageAccount) -> some View {
        Text(verbatim: account.title).phoneFont(H.rowSize, .semibold).foregroundStyle(C.text)
        // The current chat still owns this account after a priority change,
        // even while its old limit readings are withheld.
        if account.id.kind == AgentKinds.claude.id, account.organization != nil,
           host.activeClaude?.utf8.elementsEqual(account.id.name.utf8) == true {
            Text("In use").phoneFont(H.detailSize, .semibold).foregroundStyle(C.accent)
                .padding(.horizontal, H.gap / 2)
                .background(Capsule().fill(C.accent.opacity(0.12)))
        }
        if let organization = account.organization, !organization.isEmpty {
            Text(verbatim: organization).phoneFont(H.detailSize).foregroundStyle(C.soft)
        }
    }
}
