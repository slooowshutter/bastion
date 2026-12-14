import Foundation

/// A verified primary chat. The stored preference and the host's decision
/// to schedule a restart are different after a failed automatic restart.
public struct UsageWait: Equatable, Identifiable, Sendable {
    private let chat: BNChat
    private let organizationID: String
    private let projectID: String
    private let createdMs: UInt64
    public let workspace: String
    public let agent: String
    public let automatic: Bool
    public private(set) var canChange: Bool

    public var id: String { chat.chatID }
    public var title: String { chat.title.isEmpty ? "Untitled chat" : chat.title }
    public var account: String { OrganizationAccounts.display(chat.account) ?? "" }
    public var action: String { automatic ? "Wait for me" : "Restart automatically" }

    public static func list(in work: WorkState) -> [Self]? {
        let waiting = work.chats.filter { $0.state == .limitWait && $0.parentChatID.isEmpty }
        guard !waiting.isEmpty else { return [] }
        let chats = Dictionary(grouping: work.chats, by: \.chatID)
        let spaces = Dictionary(grouping: work.workspaces, by: \.workspaceID)
        let projects = Dictionary(grouping: work.projects, by: \.projectID)
        let owners = Dictionary(grouping: work.organizations, by: \.organizationID)
        var rows: [Self] = []
        for chat in waiting {
            guard !chat.chatID.isEmpty, chats[chat.chatID]?.count == 1, !chat.workspaceID.isEmpty,
                  let matches = spaces[chat.workspaceID], matches.count == 1, let space = matches.first else { return nil }
            guard space.state == .ready else { continue }
            guard let found = projects[space.projectID], found.count == 1, let project = found.first else { return nil }
            if project.chief { continue }
            guard let groups = owners[project.organizationID], groups.count == 1, let owner = groups.first else { return nil }
            let agentID = AgentKinds.orClaude(chat.agent)
            let agents = work.agents.filter { $0.agentID == agentID }
            guard agents.count <= 1 else { return nil }
            let kind = agents.first?.kind ?? AgentKinds.all.first { $0.builtInID == agentID }?.kind
            let standard = (kind == .claude || kind == .codex) && agents.first?.hasModelProvider != true
            let valid = ["", "on", "off"]
            let known = valid.contains(chat.continueAtReset) && valid.contains(owner.continueAtReset)
            guard known else { return nil }
            let enabled = ChatAccounts.goesOn(chat: chat.continueAtReset, organization: owner.continueAtReset)
            let labels = [chat.title, space.label]
            let safe = labels.allSatisfy { label in
                label.isEmpty || (!label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                    !label.unicodeScalars.contains { $0.properties.isBidiControl || $0.properties.generalCategory == .control })
            }
            let verified = standard && safe && BastionID.isValid(chat.chatID) && BastionID.isValid(space.workspaceID)
                && BastionID.isValid(project.projectID) && BastionID.isValid(owner.organizationID)
                && chat.pendingApprovals == 0 && !chat.hasRetry && chat.lastSeq > 0
            rows.append(Self(chat: chat, organizationID: owner.organizationID, projectID: project.projectID,
                             createdMs: space.createdMs, workspace: space.label,
                             agent: AgentKinds.name(ofAgent: agentID, in: work.agents),
                             automatic: enabled, canChange: verified))
        }
        // The confirmation names the workspace and chat. An ID alone cannot
        // help the owner distinguish two identically labelled confirmations.
        let byName = Dictionary(grouping: rows.indices) { i in
            [rows[i].workspace, rows[i].title].map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        }
        for indices in byName.values where indices.count > 1 {
            for i in indices { rows[i].canChange = false }
        }
        return rows.sorted {
            let left = $0.chat.activeMs, right = $1.chat.activeMs
            if left == right { return $0.id < $1.id }
            if left == 0 || right == 0 { return right == 0 }
            return left < right
        }
    }

    public static func summary(_ rows: [Self]) -> String {
        if rows.isEmpty { return "No chat waits for a reset." }
        let count = rows.count
        let armed = rows.count { $0.chat.continuesAtMs != 0 }
        let waiting = count == 1 ? "1 chat waits for a reset." : "\(count) chats wait for a reset."
        if armed == 0 { return waiting + " No automatic restart is scheduled." }
        return waiting + (armed == 1 ? " 1 automatic restart is scheduled." : " \(armed) automatic restarts are scheduled.")
    }

    public static func restartExplanation(_ rows: [Self]) -> String? {
        var times = Set<UInt64>()
        var shared = false
        for row in rows where row.canChange && row.automatic {
            let time = row.chat.continuesAtMs
            guard time > 0, Date(timeIntervalSince1970: Double(time) / 1000) < .distantFuture else { continue }
            if !times.insert(time).inserted { shared = true }
        }
        guard !times.isEmpty else { return nil }
        let message = "At a scheduled restart, the Mac checks for an available account. "
            + "If the turn produced nothing, it resends the original prompt. Otherwise it sends “Continue.”"
        return shared ? message + " Chats scheduled together restart one at a time." : message
    }

    public func confirmsChange(from previous: Self) -> Bool {
        guard previous.canChange, canChange, automatic != previous.automatic,
              chat.continueAtReset == (automatic ? "on" : "off"),
              chat.continuesAtMs == 0 || (automatic && Date(timeIntervalSince1970: Double(chat.continuesAtMs) / 1000) < .distantFuture),
              workspace == previous.workspace, createdMs == previous.createdMs, projectID == previous.projectID,
              organizationID == previous.organizationID, agent == previous.agent else { return false }
        var expected = previous.chat
        expected.continueAtReset = chat.continueAtReset
        expected.continuesAtMs = chat.continuesAtMs
        return expected == chat
    }

    public func restartNotice(now: Date, timeZone: TimeZone, locale: Locale) -> String? {
        guard canChange else { return nil }
        if chat.continueAtReset == "off", chat.continuesAtMs == 0 { return "“\(title)” waits for you." }
        guard chat.continueAtReset == "on" else { return nil }
        if chat.continuesAtMs == 0 { return "Automatic restart is on for “\(title)”. No restart is scheduled." }
        guard Date(timeIntervalSince1970: Double(chat.continuesAtMs) / 1000) > now,
              let time = date(chat.continuesAtMs, now: now, timeZone: timeZone, locale: locale) else { return nil }
        return "“\(title)” has a restart scheduled for \(time)."
    }

    private func date(_ ms: UInt64, now: Date, timeZone: TimeZone, locale: Locale) -> String? {
        guard ms > 0 else { return nil }
        let value = Date(timeIntervalSince1970: Double(ms) / 1000)
        guard value < .distantFuture else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        if calendar.isDate(now, inSameDayAs: value) { return ChatRows.time(ms, timeZone: timeZone, locale: locale) }
        return value.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: locale,
                                                 calendar: calendar, timeZone: timeZone))
    }

    public func detail(now: Date, timeZone: TimeZone, locale: Locale) -> String {
        func date(_ ms: UInt64) -> String? {
            self.date(ms, now: now, timeZone: timeZone, locale: locale)
        }
        let activity = date(chat.activeMs).map { "Last active \($0)" }
        let reset = date(chat.resetsAtMs).map { "Reset \($0)" } ?? "Reset time unknown"
        let next = date(chat.continuesAtMs).map { "Restart scheduled for \($0)" }
            ?? (chat.continueAtReset == "on" ? "No restart is scheduled" : "Waits for you")
        return [activity, reset, next].compactMap { $0 }.joined(separator: " · ")
    }

    public func confirmation(on machine: String) -> String {
        let detail = automatic
            ? "Only this chat will wait for you after a limit. Any scheduled restart for this wait will be cancelled."
            : "Allow this chat to restart automatically when the Mac can continue. Work may resume while you’re away, including after future limits."
        return "“\(title)” in \(workspace) on \(machine)\n\n\(detail)"
    }

    var request: BNCheckedChatAction {
        var command = BNCheckedChatAction()
        command.expected = chat
        command.continueAtReset = !automatic
        return command
    }
}
