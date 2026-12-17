import BastionKit
import SwiftUI

@MainActor @Observable
final class AccountClaudeEditor {
    let change = UsageChange<ClaudePreference>()
    private var drafts = Set<String>()
    var editing: Bool { !drafts.isEmpty }
    var locked: Bool { change.prepared || change.busy }

    func editing(_ row: String, dirty: Bool) {
        guard drafts.contains(row) != dirty else { return }
        if dirty { drafts.insert(row) } else { drafts.remove(row) }
    }
}

/// Only a live organization can supply the order. The account page's form
/// can already contain edits that the Mac has not yet accepted.
struct AccountClaudeChoices: Equatable {
    typealias Target = UsageChange<ClaudePreference>.Target
    let mac: LiveMachineTarget
    let workspace: String?
    let query: String
    let targets: [Target]

    @MainActor init?(_ ref: OrganizationRef, source: AccountSource, model: SettingsModel) {
        let work = source.work
        let visible = model.results?.contains { result in
            result.page.id == .account && result.rows.contains { $0.id == AccountRow.accounts.id }
        } ?? (model.page == .account)
        let records = work.hosts().filter { $0.chip.id == ref.hostID }
        guard visible, !model.confirmingRestore, records.count == 1,
              let app = model.app, app.work === work, work.settingsOrganization == ref,
              source.isConnected(ref.hostID), work.isConnected(ref.hostID),
              let mac = LiveMachineTarget.resolve(ref.hostID, in: app), !mac.welcome.isEmpty,
              let generation = app.dashboardGeneration(ref.hostID),
              let host = app.hosts[ref.hostID], let epoch = host.state.epoch,
              records.first?.work.organizations == host.work.organizations,
              let machine = OrganizationAccounts.display(mac.record.name), machine == mac.record.name,
              records.first?.chip.name == machine,
              app.hosts.values.count(where: { OrganizationAccounts.display($0.record.name)?.lowercased() == machine.lowercased() }) == 1,
              let owner = work.organizationHost(of: ref)?.organization,
              work.organizationForm(of: ref)?.organization == owner,
              owner.accountChange.isEmpty || ChatAccounts.Change(rawValue: owner.accountChange) != nil,
              owner.accounts.allSatisfy({ OrganizationAccounts.display($0.name) == $0.name })
        else { return nil }
        let organizations = host.work.organizations
        var choices: [Target] = []
        for account in owner.accounts where account.agent == AgentKinds.claude.id {
            guard let policy = ClaudePreference(account.name, in: organizations),
                  policy.owner == owner, policy.account == account else { return nil }
            choices.append(Target(hostID: ref.hostID, machine: machine, connection: mac.connection,
                                  policy: policy, revision: generation, epoch: epoch))
        }
        guard choices.first?.policy.first == true else { return nil }
        self.mac = mac
        workspace = work.selectedWorkspaceID
        query = model.query
        targets = choices
    }
}

struct AccountClaudePreference: View {
    private typealias Target = AccountClaudeChoices.Target
    private struct Visit: Equatable {
        let choices: AccountClaudeChoices
        let generation: Int
        let id = UUID()
    }

    @ObservedObject var model: SettingsModel
    // The host can reconnect without changing the enclosing account rows.
    @ObservedObject var work: WorkController
    let source: AccountSource
    let ref: OrganizationRef
    let editor: AccountClaudeEditor
    let canChoose: @MainActor () -> Bool
    @State private var visit: Visit?
    @State private var chosen: Target?

    private var choices: AccountClaudeChoices? { AccountClaudeChoices(ref, source: source, model: model) }
    private var editable: Bool { canChoose() && !editor.editing }

    var body: some View {
        let live = choices
        let tokens = model.tokens
        let label = "Account for new chats"
        VStack(alignment: .leading, spacing: 0) {
            if let live, let shown = visit, shown.choices == live, let first = live.targets.first {
                let active = editable
                let enabled = active && !editor.locked && live.targets.count > 1
                AccountRowFrame(
                    label: label,
                    description: "Automatic uses this order to break ties. Check the setting in Usage. Choosing another account here restores account order.",
                    note: active ? editor.change.message : nil, noteIsInfo: editor.change.busy, tokens: tokens
                ) {
                    ProjectMenuField(
                        id: "account.forNewChats", choices: live.targets.map {
                            ProjectsMenuChoice(value: $0.policy.account.accountID, label: $0.policy.account.name)
                        }, value: first.policy.account.accountID, label: label, tokens: tokens
                    ) { id in
                        guard enabled, let target = live.targets.first(where: { $0.policy.account.accountID == id }),
                              !target.policy.first else { return }
                        Task { await choose(target, in: shown) }
                    }
                    .disabled(!enabled)
                    .opacity(enabled ? 1 : SettingsMetrics.offAlpha)
                }
                if active, let chosen, editor.change.prepared, live.targets.contains(chosen) {
                    HStack(spacing: AgentsMetrics.buttonSpacing) {
                        Text(verbatim: chosen.policy.confirmation(on: chosen.machine))
                            .foregroundStyle(Color(tokens.text))
                            .fixedSize(horizontal: false, vertical: true)
                            .text(tokens, SettingsMetrics.descriptionFont)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        AccountButton(id: "account.forNewChats.cancel", title: "Cancel", tokens: tokens) {
                            guard visit == shown, self.chosen == chosen, !editor.change.busy else { return }
                            editor.change.cancel()
                            self.chosen = nil
                        }
                        AccountButton(id: "account.forNewChats.confirm", title: "Confirm",
                                      label: "Confirm \(chosen.policy.account.name) for new Claude chats in \(chosen.policy.owner.name) on \(chosen.machine)",
                                      tokens: tokens) {
                            Task { await confirm(chosen, in: shown) }
                        }
                    }
                    .padding(.bottom, AccountMetrics.rowPadding)
                }
            }
        }
        .task(id: live) {
            retire()
            guard let live, await live.mac.connection.connectionVersion == Limits.protocolVersion,
                  let generation = await live.mac.connection.chatActionGeneration,
                  !Task.isCancelled, choices == live else { return }
            visit = Visit(choices: live, generation: generation)
        }
        .onDisappear { retire() }
        .background(AccountWindowWatcher { retire() })
    }

    private func retire() {
        visit = nil
        chosen = nil
        editor.change.updated(nil)
    }

    private func current(_ target: Target, in shown: Visit) -> Target? {
        guard visit == shown, editable, choices == shown.choices else { return nil }
        return shown.choices.targets.first { $0 == target }
    }

    private func choose(_ target: Target, in shown: Visit) async {
        guard await target.connection.chatActionGeneration == shown.generation,
              !editor.locked, current(target, in: shown) != nil else { return }
        chosen = target
        _ = await editor.change.prepare(target) { current(target, in: shown) }
    }

    private func confirm(_ target: Target, in shown: Visit) async {
        guard visit == shown, chosen == target, editor.change.prepared else { return }
        await editor.change.confirm { current(target, in: shown) }
    }
}
