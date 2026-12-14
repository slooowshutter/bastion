import BastionKit
import SwiftUI

/// The Usage row supplies the consent context. The same stopped-turn checks
/// as Needs you still govern the change and any subsequent retry.
@MainActor final class PhoneUsageWaitChoice: Identifiable {
    let id = UUID()
    let ask: NeedsYouAsk
    let target: NeedsYouLimitTarget
    let link: PhoneMachineLink.ID
    let selected: UsageWaitAction.Target
    private let live: @MainActor () -> [UsageWaitAction.Target]?
    private var closed = false
    private var sent = NeedsYouLimitAction.idle

    init?(_ selected: UsageWaitAction.Target, recordID: String, model: PhoneModel,
          live: @escaping @MainActor () -> [UsageWaitAction.Target]?) {
        let policy = selected.policy
        let generation = model.modelListsConnection[recordID, default: 0]
        guard policy.canChange, !policy.account.isEmpty, !policy.workspace.isEmpty,
              let machine = PhoneMachineLink(recordID, hosts: model.hosts, connection: selected.connection, generation: generation),
              machine.id.commandGeneration > 0, let epoch = machine.id.epoch,
              selected == .init(hostID: machine.id.source.hostID, machine: selected.machine,
                                connection: selected.connection, policy: policy, revision: generation, epoch: epoch),
              let chat = machine.host.work.chats.first(where: { $0.chatID == policy.id }),
              chat.account.utf8.elementsEqual(policy.account.utf8), chat.continuesAtMs == 0 else { return nil }
        let ask = NeedsYouAsk(recordID: recordID, workspaceID: chat.workspaceID, chatID: chat.chatID,
                              workspace: policy.workspace, chat: policy.title, line: "", age: "",
                              machine: PhoneRoot.machine(of: machine.host.record), stoppedAtLimit: chat)
        guard let target = model.limitTarget(ask), target.connection == machine.id.source.connection,
              !target.alternatives.isEmpty,
              OrganizationAccounts.claudeOwner(of: chat.account, in: machine.host.work.organizations) == target.organization
        else { return nil }
        self.ask = ask
        self.target = target
        self.link = machine.id
        self.selected = selected
        self.live = live
    }

    var context: String {
        "“\(ask.chat)” in \(ask.workspace) on \(selected.machine) · \(target.organization.name)"
    }

    /// Resolve a card against the same local publication as Usage. Only the
    /// selected wait may change as part of the confirmed account switch.
    static func forAsk(
        _ ask: NeedsYouAsk, model: PhoneModel, visible: @escaping @MainActor () -> Bool
    ) -> PhoneUsageWaitChoice? {
        guard visible(), let stopped = ask.stoppedAtLimit,
              let waiting = PhoneUsageSource.live(recordID: ask.recordID, model: model)?.waiting,
              let matches = waiting()?.filter({ $0.policy.id == ask.chatID }), matches.count == 1,
              let selected = matches.first,
              let pick = PhoneUsageWaitChoice(selected, recordID: ask.recordID, model: model, live: {
                  visible() ? waiting() : nil
              }), pick.target.chat == stopped, pick.target == model.limitTarget(ask),
              pick.current(in: model) == pick.target else { return nil }
        return pick
    }

    func close() { closed = true }

    /// A remounted task must not send a second command or retry an uncertain change.
    func begin(_ choice: NeedsYouLimitChoice, in model: PhoneModel) -> Bool {
        guard sent == .idle, choice.target == target,
              target.alternatives.contains(where: { $0.utf8.elementsEqual(choice.account.utf8) }) else { return false }
        sent.confirm(choice, current: current(in: model))
        return sent == .update(choice)
    }

    func received(_ answer: BNChat) {
        if case .update(let choice) = sent { sent = .wait(choice, answer) }
    }

    func beginRetry(_ expected: NeedsYouLimitTarget, in model: PhoneModel) -> Bool {
        guard case .wait = sent else { return false }
        sent.observe(current(in: model))
        return sent == .retry(expected)
    }

    /// The account event can precede the command receipt. Return the actual
    /// turn so NeedsYouLimitAction can compare both against the approved one.
    func current(in model: PhoneModel) -> NeedsYouLimitTarget? {
        guard !closed, let rows = live(), let row = rows.first(where: { $0.policy.id == ask.chatID }),
              row.policy.canChange, row.machine == selected.machine, row.connection === selected.connection,
              let machine = PhoneMachineLink(ask.recordID, hosts: model.hosts, connection: selected.connection,
                                             generation: model.modelListsConnection[ask.recordID, default: 0]),
              machine.id == link, let next = model.limitTarget(ask),
              row.policy.account.utf8.elementsEqual(next.chat.account.utf8),
              OrganizationAccounts.claudeOwner(of: next.chat.account, in: machine.host.work.organizations) == target.organization,
              next != target || row == selected else { return nil }
        return next
    }
}
