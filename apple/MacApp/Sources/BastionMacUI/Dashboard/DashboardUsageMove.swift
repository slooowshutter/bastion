import BastionKit
import Foundation
import Observation

/// One confirmation for the whole waiting list. A stream update may arrive
/// before or after a receipt. Neither alone is permission to retry the turn.
@MainActor @Observable
final class DashboardUsageMove {
    struct Visit: Equatable {
        let host: HostRecord
        let welcome: String
        let epoch: UInt32
        let generation: Int
        let stream: Int
        let app: ObjectIdentifier
        let registration: Int
        let forward: Int
        let home: Bool
        let revision: Int
        let offset: TimeInterval
        var placement: UUID?
    }

    struct Target: Equatable {
        let visit: Visit
        let order: [String]
        let machine: String
        let connection: ObjectIdentifier
        let workspace: BNWorkspace
        let project: BNProject
        let owner: BNOrganization
        let agent: BNAgent?
        var chat: BNChat
    }

    struct Choice: Equatable {
        let target: Target
        let account: String

        var confirmation: String {
            let chat = target.chat
            let title = chat.title.isEmpty ? "Untitled chat" : chat.title
            return "“\(title)” in \(target.workspace.label) on \(target.machine) · \(target.owner.name)\n" +
                "Change this chat from Claude account \(chat.account) to \(account) and retry the stopped turn? " +
                "Your default account and restart settings stay the same.\n" + ChatAccounts.costs.joined(separator: " ")
        }

        func switched(_ chat: BNChat) -> Target? {
            guard chat.lastSeq > target.chat.lastSeq, chat.account.utf8.elementsEqual(account.utf8),
                  chat.continuesAtMs == 0, chat.resetsAtMs == 0 else { return nil }
            var expected = target
            expected.chat.lastSeq = chat.lastSeq
            expected.chat.activeMs = chat.activeMs
            expected.chat.resetsAtMs = 0
            expected.chat.clearResetTooFar()
            expected.chat.account = account
            return expected.chat == chat ? expected : nil
        }
    }

    struct Source {
        let visit: Visit
        let work: WorkState
        let rows: [UsageWaitAction.Target]
        let report: DashboardUsageWarning.Report
        let now: Date

        func target(_ id: String) -> Target? {
            guard let row = rows.first(where: { $0.policy.id == id }), row.policy.canChange,
                  !row.policy.workspace.isEmpty, !row.policy.account.isEmpty,
                  let chat = work.chats.first(where: { $0.chatID == id }), chat.continuesAtMs == 0,
                  chat.account.utf8.elementsEqual(row.policy.account.utf8),
                  ChatCapabilities(chat.capabilities).accountIsMenu, ChatCapabilities(chat.capabilities).showsLimits,
                  let space = work.workspaces.first(where: { $0.workspaceID == chat.workspaceID }),
                  space.moveID.isEmpty, space.movedToHostID.isEmpty, space.movedMs == 0,
                  let project = work.projects.first(where: { $0.projectID == space.projectID }),
                  let owner = OrganizationAccounts.claudeOwner(of: chat.account, in: work.organizations),
                  owner.organizationID == project.organizationID else { return nil }
            let agentID = AgentKinds.orClaude(chat.agent)
            let agent = work.agents.first { $0.agentID == agentID }
            if let agent {
                guard agent.kind == .claude, !agent.hasModelProvider else { return nil }
            } else if agentID != AgentKinds.claude.builtInID { return nil }
            return Target(visit: visit, order: rows.map(\.policy.id), machine: row.machine,
                          connection: ObjectIdentifier(row.connection), workspace: space, project: project,
                          owner: owner, agent: agent, chat: chat)
        }

        func choices(_ row: UsageWaitAction.Target) -> [Choice] {
            guard rows.contains(row), let target = target(row.policy.id) else { return [] }
            let names = ChatAccounts.names(of: target.owner.accounts)
            return ChatAccounts.others(names, current: target.chat.account).compactMap { name in
                guard report.available(name, now: now) else { return nil }
                return Choice(target: target, account: name)
            }
        }
    }

    struct Pending {
        let id = UUID()
        let choice: Choice
        let restart: UsageWaitAction
    }

    enum Phase: Equatable {
        case asking, checking, changing(BNChat?), waiting(BNChat), retrying
    }

    private(set) var pending: Pending?
    private(set) var phase: Phase = .asking
    private(set) var message: String?

    private func live(_ request: Pending, in usage: DashboardUsage) -> Source? {
        guard usage.move === self, !request.restart.busy, !request.restart.prepared,
              let source = usage.moveSource(checkCover: true), source.visit == request.choice.target.visit,
              source.report.available(request.choice.account, now: source.now) else { return nil }
        return source
    }

    func choose(_ choice: Choice, restart: UsageWaitAction, in usage: DashboardUsage) {
        let request = Pending(choice: choice, restart: restart)
        guard pending == nil, let source = live(request, in: usage),
              let row = source.rows.first(where: { $0.policy.id == choice.target.chat.chatID }),
              source.choices(row).contains(choice) else { return }
        message = nil
        phase = .asking
        pending = request
    }

    func clear(_ result: String? = nil) {
        pending = nil
        message = result
        phase = .asking
    }

    func cancel(_ request: Pending) {
        guard request.id == pending?.id else { return }
        switch phase {
        case .asking: clear()
        case .waiting: clear("The account may have changed. No retry was sent. Check the chat.")
        default: break
        }
    }

    private func stale() {
        switch phase {
        case .asking, .checking: clear("This wait or its available accounts changed. Check Usage again.")
        case .changing, .waiting: clear("Couldn’t verify the account change. No retry was sent. Check the chat.")
        case .retrying: clear("Couldn’t verify the retry. Check the chat before continuing.")
        }
    }

    func confirm(_ request: Pending, in usage: DashboardUsage) async {
        guard request.id == pending?.id, phase == .asking else { return }
        let choice = request.choice
        let target = choice.target
        let visit = target.visit
        let id = target.chat.chatID
        guard let source = live(request, in: usage), source.target(id) == target,
              let connection = source.rows.first(where: { $0.policy.id == id })?.connection else { stale(); return }
        phase = .checking
        do {
            let version = await connection.connectionVersion
            let generation = await connection.chatActionGeneration
            guard pending?.id == request.id else { return }
            guard !Task.isCancelled, version == Limits.protocolVersion, generation == visit.generation,
                  let current = live(request, in: usage), current.target(id) == target else { stale(); return }
            let end = UInt64(max(0, current.now.timeIntervalSince1970 * 1000))
            let start = end > UsageSummary.span ? end - UsageSummary.span : 0
            let history = try await connection.limitHistory(fromMs: start, toMs: end)
            let verified = await connection.chatActionGeneration
            guard pending?.id == request.id else { return }
            guard !Task.isCancelled, verified == visit.generation,
                  let latest = live(request, in: usage), latest.target(id) == target else { stale(); return }
            let samples = history.samples.filter { $0.account == choice.account }
            let fresh = DashboardUsageWarning.Report(owners: latest.work.organizations, samples: samples,
                                                     range: start..<end, cut: history.cut)
            guard fresh.available(choice.account, now: latest.now) else { stale(); return }

            phase = .changing(nil)
            let receipt = try await connection.updateChat(target.chat, account: choice.account,
                                                           generation: visit.generation, expectedHostID: visit.welcome)
            guard pending?.id == request.id else { return }
            guard !Task.isCancelled, choice.switched(receipt) != nil else { stale(); return }
            if case .changing(let early?) = phase, early != receipt { stale(); return }
            phase = .waiting(receipt)
            updated(in: usage)
        } catch {
            guard pending?.id == request.id else { return }
            if phase == .checking { clear("Couldn’t verify the account limits. Nothing was changed.") }
            else { stale() }
        }
    }

    func updated(in usage: DashboardUsage) {
        guard let request = pending, phase != .retrying else { return }
        let choice = request.choice
        let id = choice.target.chat.chatID
        guard let source = live(request, in: usage), let current = source.target(id) else { stale(); return }
        if current == choice.target {
            if case .changing(.some) = phase { stale() }
            return
        }
        guard choice.switched(current.chat) == current else { stale(); return }
        if case .changing(let early) = phase {
            guard early == nil || early == current.chat else { stale(); return }
            if early == nil { phase = .changing(current.chat) }
            return
        }
        guard case .waiting(let receipt) = phase, receipt == current.chat else { stale(); return }
        phase = .retrying
        Task {
            guard request.id == pending?.id else { return }
            guard let source = live(request, in: usage), source.target(id) == current,
                  let connection = source.rows.first(where: { $0.policy.id == id })?.connection else {
                clear("Account changed. The wait changed before retry. Check the chat.")
                return
            }
            do {
                try await connection.retryChat(receipt, generation: current.visit.generation, expectedHostID: current.visit.welcome)
                guard pending?.id == request.id else { return }
                guard usage.moveSource(checkCover: true)?.visit == current.visit else { stale(); return }
                clear("Changed to Claude account \(choice.account). The Mac accepted the retry.")
            } catch {
                guard pending?.id == request.id else { return }
                clear("Account changed. Couldn’t verify the retry. Check the chat before continuing.")
            }
        }
    }
}

private extension DashboardUsageWarning.Report {
    func available(_ account: String, now: Date) -> Bool {
        guard !cut, !incomplete else { return false }
        let samples = latest.filter { $0.account.utf8.elementsEqual(account.utf8) }
        return samples.contains { $0.window == UsageSummary.session || $0.window == UsageSummary.week }
            && samples.allSatisfy {
                let age = now.timeIntervalSince1970 * 1000 - Double($0.tsMs)
                return $0.kind == AgentKinds.claude.id && age >= 0 && age <= Double(UsageSummary.span)
                    && ($0.usedPercent ?? 100) < 100
                    && Date(timeIntervalSince1970: Double($0.resetsAtMs) / 1000) > now
            }
    }
}
