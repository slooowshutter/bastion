import BastionKit
import Foundation

struct StatusContext: Equatable {
    let used: UInt64
    let capacity: UInt64

    init?(_ usage: ChatUsage, modelID: String) {
        guard !modelID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              usage.model.utf8.elementsEqual(modelID.utf8), let count = usage.contextUsed,
              let size = usage.contextWindow, size > 0, count <= size else { return nil }
        used = count
        capacity = size
    }
}

struct StatusFable: Equatable {
    let percent: Int
    let reset: UInt64
    let reported: Date
    let timeZone: TimeZone

    init?(account: String, points: [LimitPoint], interval: Range<UInt64>, now: Date, timeZone: TimeZone) {
        let current = WorkspaceStages.ms(now)
        guard !account.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, interval.upperBound <= current else { return nil }
        // Validate after choosing the newest. A newer unknown or expired
        // sample must never bring back an earlier percentage.
        let samples = points.lazy.filter {
            $0.window == UsageSummary.fable && AgentKinds.orClaude($0.kind) == AgentKinds.claude.id
                && $0.account.utf8.elementsEqual(account.utf8)
        }
        guard let point = samples.max(by: { $0.tsMs < $1.tsMs }),
              samples.count(where: { $0.tsMs == point.tsMs }) == 1,
              point.tsMs > 0, interval.contains(point.tsMs), current - point.tsMs < UsageSummary.span,
              let used = point.usedPercent, used.isFinite, (0...100).contains(used),
              point.resetsAtMs == 0 || (point.resetsAtMs > current && point.resetsAtMs - point.tsMs <= UsageSummary.span)
        else { return nil }
        percent = Int(used.rounded())
        reset = point.resetsAtMs
        reported = Date(timeIntervalSince1970: Double(interval.upperBound) / 1000)
        self.timeZone = timeZone
    }

    /// Limit history names only a kind and alias. Two assignments with
    /// the same name cannot establish which account supplied a sample.
    static func canRead(_ record: BNChat, workspace: BNWorkspace, in work: WorkState) -> Bool {
        let id = AgentKinds.orClaude(record.agent)
        let agents = work.agents.filter { $0.agentID == id }
        let projects = work.projects.filter { $0.projectID == workspace.projectID }
        guard agents.isEmpty ? id == AgentKinds.claude.builtInID : agents.count == 1 && agents.first?.kind == .claude,
              record.capabilities.isEmpty || record.capabilities.contains("limits"),
              projects.count == 1, let project = projects.first, !project.organizationID.isEmpty else { return false }
        let owners = work.organizations.filter { $0.organizationID == project.organizationID }
        guard owners.count == 1, let owner = owners.first,
              ChatAccounts.names(of: owner.accounts).contains(where: { $0.utf8.elementsEqual(record.account.utf8) }) else { return false }
        let matches: (BNAgentAccount) -> Bool = { AgentKinds.orClaude($0.agent) == AgentKinds.claude.id && $0.name == record.account }
        return owner.accounts.count(where: matches) <= 1 && !work.organizations.contains {
            $0.organizationID != owner.organizationID && $0.accounts.contains(where: matches)
        }
    }
}

extension AppStatusState {
    @MainActor mutating func readMeters(
        chat: ShownChat, held: ChatState, hosts: [WorkHost], modelID: String, account: String,
        usage: UsageController, connection: Connection?
    ) {
        context = nil
        fable = nil
        guard !chat.hostID.isEmpty, !chat.workspaceID.isEmpty, !chat.chatID.isEmpty,
              hostID == chat.hostID, workspaceID == chat.workspaceID, frontChatID == chat.chatID,
              machines.count(where: { $0.id == hostID }) == 1, machines.first(where: { $0.id == hostID })?.state == .ready,
              hosts.count(where: { $0.chip.id == hostID }) == 1, let work = hosts.first(where: { $0.chip.id == hostID })?.work,
              !work.isChiefWorkspace(chat.workspaceID) else { return }
        let spaces = work.workspaces.filter { $0.workspaceID == chat.workspaceID }
        let records = work.chats.filter { $0.chatID == chat.chatID }
        guard spaces.count == 1, let workspace = spaces.first, workspace.state == .ready,
              records.count == 1, let record = records.first, record.workspaceID == chat.workspaceID,
              held.chat.chatID == chat.chatID, held.chat.workspaceID == chat.workspaceID,
              record.parentChatID == held.chat.parentChatID, record.createdMs == held.chat.createdMs,
              record.nativeSessionID == held.chat.nativeSessionID, record.agent == held.chat.agent,
              record.account.utf8.elementsEqual(account.utf8), held.chat.account.utf8.elementsEqual(account.utf8),
              record.model.utf8.elementsEqual(modelID.utf8), held.chat.model.utf8.elementsEqual(modelID.utf8),
              held.lastSeq >= record.lastSeq, held.lastSeq >= held.chat.lastSeq else { return }
        if held.lastSeq > 0 { context = StatusContext(held.usage, modelID: modelID) }
        // A chat's native limit windows carry neither an account nor a
        // timestamp. Use only a complete history from this connection.
        guard let connection, let source = usage.verifiedSummary(for: chat.hostID, on: connection),
              source.limitsComplete, StatusFable.canRead(record, workspace: workspace, in: work) else { return }
        fable = StatusFable(account: account, points: usage.summary.points, interval: source.interval, now: usage.now(), timeZone: usage.timeZone)
    }
}

extension AppStatusWords {
    static func context(_ state: AppStatusState) -> StatusBarItem? {
        guard let reading = state.context else { return nil }
        let percent = Double(reading.used) / Double(reading.capacity) * 100
        let detail = "\(reading.used) of \(reading.capacity)"
        return StatusBarItem(.context, text: "\(Int(percent.rounded()))%", detail: detail,
                             tooltip: "The context of this chat holds \(detail) tokens", tone: percent > 80 ? .warn : .plain)
    }

    static func fable(_ state: AppStatusState, _ actions: AppStatusActions) -> StatusBarItem? {
        guard let reading = state.fable else { return nil }
        var tooltip = "\(reading.percent)% of the weekly Fable limit"
        if reading.reset > 0 {
            tooltip += ". " + UsageSummary.resetText(reading.reset, window: UsageSummary.fable, now: reading.reported, timeZone: reading.timeZone)
        }
        return StatusBarItem(.fable, text: "\(reading.percent)%", detail: UsageSummary.label(of: UsageSummary.fable),
                             tooltip: tooltip, click: { _ in actions.openUsage() })
    }
}
