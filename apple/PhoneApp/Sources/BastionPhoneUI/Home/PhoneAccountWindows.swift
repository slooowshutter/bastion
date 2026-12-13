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
    /// Agent IDs name registry entries. The limit history instead keys each alias by agent kind,
    /// without its organization. An alias shared by two Claude accounts is ambiguous.
    static func activeClaude(in work: WorkState, chatID: String) -> String? {
        guard let chat = work.chats.first(where: { $0.chatID == chatID }),
            !chat.account.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            let space = work.workspaces.first(where: { $0.workspaceID == chat.workspaceID }),
            let project = work.projects.first(where: { $0.projectID == space.projectID })
        else { return nil }
        let id = AgentKinds.orClaude(chat.agent)
        if let agent = work.agents.first(where: { $0.agentID == id }) {
            guard agent.kind == .claude, !agent.hasModelProvider else { return nil }
        } else if id != AgentKinds.claude.builtInID { return nil }
        return uniquelyOwnedClaude(chat.account, in: work, organization: project.organizationID) ? chat.account : nil
    }

    static func uniquelyOwnedClaude(_ name: String, in work: WorkState, organization: String) -> Bool {
        let owners = work.organizations.flatMap { org in
            org.accounts.filter { AgentKinds.orClaude($0.agent) == AgentKinds.claude.id && $0.name == name }
                .map { _ in org.organizationID }
        }
        return owners == [organization]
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
    static func claudeRows(_ report: PhoneUsageReport, organizations: [BNOrganization]) -> [Self] {
        let kind = AgentKinds.claude.id
        var rows = rows(report, organizations: organizations).filter { $0.id.kind == kind }
        var seen = Set(rows.map(\.id.name))
        for org in organizations {
            for account in org.accounts where AgentKinds.orClaude(account.agent) == kind {
                guard !account.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                    seen.insert(account.name).inserted else { continue }
                let owners = organizations.filter { org in
                    org.accounts.contains { AgentKinds.orClaude($0.agent) == kind && $0.name == account.name }
                }
                rows.append(Self(id: ID(kind: kind, name: account.name), title: account.name,
                    organization: owners.count == 1 ? org.name : nil, windows: []))
            }
        }
        return rows.map { account in
            let windows = PhoneAccountWindow.allCases.map { window in
                account.windows.first { $0.id.name == window.rawValue } ??
                    PhoneUsageReport.Limit(
                        id: .init(kind: kind, account: account.id.name, name: window.rawValue), percent: nil, reset: nil, expired: false)
            }
            return Self(
                id: account.id, title: account.id.name.isEmpty ? account.title : account.id.name,
                organization: account.organization, windows: windows)
        }
    }

    func windows(first choice: PhoneAccountWindow) -> [PhoneUsageReport.Limit] {
        guard let index = windows.firstIndex(where: { $0.id.name == choice.rawValue }), index != 0 else { return windows }
        var ordered = windows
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
        guard candidates.count == 1, let account = candidates.first, !account.id.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              host.organizations.flatMap(\.accounts).filter({
                  AgentKinds.orClaude($0.agent) == account.id.kind && $0.name == account.id.name
              }).count == 1 else { return nil }
        return account.windows.first { $0.id.name == PhoneAccountWindow.five.rawValue }?.id
    }
}

struct PhoneAccountWindows: View {
    let accounts: [PhoneHomeUsageAccount]
    let host: PhoneUsageSource
    let scope: String
    @Binding var choice: PhoneAccountWindow
    var settings: (@MainActor () -> Void)? = nil

    var body: some View {
        let highlighted = settings == nil || choice != .five ? nil : PhoneHomeUsageAccount.highlightedSession(accounts, host: host)
        let local = Date()
        let offset = host.now.timeIntervalSince(local)
        let resets = accounts.flatMap(\.windows).compactMap(\.reset).filter { $0 > host.now }.map { $0.addingTimeInterval(-offset) }.sorted()
        VStack(alignment: .leading, spacing: H.gap) {
            if accounts.contains(where: { $0.windows.contains { PhoneAccountWindow(rawValue: $0.id.name) != nil } }) {
                selector
            }
            // Expire the displayed readings at the reported reset times, without polling.
            TimelineView(.explicit([local] + resets)) { time in
                VStack(alignment: .leading, spacing: H.gap) {
                    ForEach(accounts) { account in
                        PhoneHairline()
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: H.gap) { title(account) }
                            VStack(alignment: .leading) { title(account) }
                        }
                        .accessibilityElement(children: .combine)
                        ForEach(account.windows(first: choice)) { limit in
                            PhoneHomeUsageMeter(
                                limit: limit, now: time.date.addingTimeInterval(offset),
                                prominent: limit.id.name == choice.rawValue, scope: scope,
                                settings: highlighted == limit.id ? settings : nil)
                        }
                    }
                }
            }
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
        if account.id.kind == AgentKinds.claude.id && account.id.name == host.activeClaude {
            Text("In use").phoneFont(H.detailSize, .semibold).foregroundStyle(C.accent)
                .padding(.horizontal, H.gap / 2)
                .background(Capsule().fill(C.accent.opacity(0.12)))
        }
        if let organization = account.organization, !organization.isEmpty {
            Text(verbatim: organization).phoneFont(H.detailSize).foregroundStyle(C.soft)
        }
    }
}
