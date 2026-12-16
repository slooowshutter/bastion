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
    public static let resetTooFarReason = "Waits for you, the reset is too far"

    // The host may choose a different account's reset, even if this chat has no reset date.
    public static func resetTooFar(_ chat: BNChat) -> Bool {
        chat.state == .limitWait && chat.continuesAtMs == 0 && chat.resetTooFar
    }

    public var resetTooFar: Bool { Self.resetTooFar(chat) }
    public var canChangeRestart: Bool { canChange && !resetTooFar }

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
            guard known, !chat.hasResetTooFar || Self.resetTooFar(chat) else { return nil }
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

    // The host can retain a timer until it rechecks the organization default at the deadline.
    private var scheduledRestart: UInt64? {
        let time = chat.continuesAtMs
        guard automatic, time > 0, Date(timeIntervalSince1970: Double(time) / 1000) < .distantFuture else { return nil }
        return time
    }

    public static func summary(_ rows: [Self]) -> String {
        if rows.isEmpty { return "No chat waits for a reset." }
        let count = rows.count
        let armed = rows.count { $0.scheduledRestart != nil }
        let waiting = count == 1 ? "1 chat waits for a reset." : "\(count) chats wait for a reset."
        if armed == 0 { return waiting + " No automatic restart is scheduled." }
        return waiting + (armed == 1 ? " 1 automatic restart is scheduled." : " \(armed) automatic restarts are scheduled.")
    }

    private struct AccountReset: Hashable {
        let kind: String
        let account: String
        let reset: UInt64
        let ownerSince: UInt64

        /// Each supplied point is the latest reading of one official window.
        /// Conflicting or missing readings cannot identify a limit by time alone.
        func window(in latest: [LimitPoint], now: Date) -> String? {
            var match: String?
            var seen = Set<String>()
            for point in latest where AgentKinds.orClaude(point.kind) == kind
                && point.account.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == account.lowercased() {
                guard point.kind == kind, point.account.utf8.elementsEqual(account.utf8),
                      point.tsMs > 0, point.tsMs >= ownerSince,
                      Date(timeIntervalSince1970: Double(point.tsMs) / 1000) <= now,
                      point.resetsAtMs > 0, point.resetsAtMs > point.tsMs,
                      Date(timeIntervalSince1970: Double(point.resetsAtMs) / 1000) < .distantFuture,
                      seen.insert(point.window).inserted else { return nil }
                guard point.resetsAtMs == reset else { continue }
                let time = Date(timeIntervalSince1970: Double(reset) / 1000)
                guard let allowance = UsageAllowance(percent: point.usedPercent, reset: time, now: now) else { return nil }
                guard allowance == .reached else { continue }
                guard match == nil, OrganizationAccounts.display(point.window) == point.window,
                      point.window == "session" || point.window.wholeMatch(of: /weekly_[a-z0-9._-]+/) != nil
                else { return nil }
                match = UsageBoard.windowTitle(point.window)
            }
            return match
        }
    }

    /// The account is where the chat waited. An automatic restart can choose
    /// another account or occur before this account's own reset.
    public static func accountSummary(
        _ rows: [Self], in work: WorkState, latest: [LimitPoint], now: Date, timeZone: TimeZone, locale: Locale
    ) -> String? {
        guard !rows.isEmpty, now.timeIntervalSince1970 > 0, now < .distantFuture,
              let live = list(in: work), live == rows else { return nil }
        let owners = work.organizations.filter { OrganizationAccounts.verified($0, in: work.organizations) }
        let spaces = Set(work.workspaces.filter {
            $0.state == .ready && $0.moveID.isEmpty && $0.movedToHostID.isEmpty && $0.movedMs == 0
        }.map(\.workspaceID))
        var groups: [AccountReset: [Self]] = [:]
        var incomplete = false
        for row in live {
            let chat = row.chat
            let id = AgentKinds.orClaude(chat.agent)
            let kind = work.agents.first(where: { $0.agentID == id }).map { AgentKinds.id($0.kind) } ?? id
            let reset = Date(timeIntervalSince1970: Double(chat.resetsAtMs) / 1000)
            guard row.canChange, spaces.contains(chat.workspaceID), now < reset, reset < .distantFuture,
                  !row.account.isEmpty, row.account.utf8.elementsEqual(chat.account.utf8),
                  let owner = owners.first(where: { $0.organizationID == row.organizationID }),
                  owner.accounts.contains(where: { $0.agent == kind && $0.name.utf8.elementsEqual(row.account.utf8) })
            else { incomplete = true; continue }
            let key = AccountReset(kind: kind, account: row.account, reset: chat.resetsAtMs, ownerSince: owner.createdMs)
            groups[key, default: []].append(row)
        }
        guard !groups.isEmpty else { return nil }
        let format = Date.FormatStyle(date: .abbreviated, time: .standard, locale: locale, timeZone: timeZone)
        let order = groups.keys.sorted { ($0.reset, $0.kind, $0.account) < ($1.reset, $1.kind, $1.account) }
        var lines: [String] = []
        var checkedSwitches = Set<String>()
        for key in order {
            guard let waits = groups[key] else { continue }
            let who = "\(AgentKinds.name(ofKind: key.kind)) · \(key.account)"
            let count = waits.count == 1 ? "1 chat" : "\(waits.count) chats"
            let reset = Date(timeIntervalSince1970: Double(key.reset) / 1000)
            let seconds = reset.timeIntervalSince(now)
            let remaining = seconds < 60 ? "<1 min" : Duration.seconds(seconds).formatted(
                .units(allowed: [.days, .hours, .minutes], width: .abbreviated, maximumUnitCount: 2,
                       fractionalPart: .hide(rounded: .down)).locale(locale))
            let time = "\(reset.formatted(format)) (in \(remaining))"
            let window = key.window(in: latest, now: now).map { "\($0) resets" } ?? "Reset"
            var scheduled = 0
            var uncertain = false
            for wait in waits where wait.chat.continuesAtMs != 0 {
                let restart = Date(timeIntervalSince1970: Double(wait.chat.continuesAtMs) / 1000)
                if wait.automatic, restart > now, restart < .distantFuture { scheduled += 1 }
                else { uncertain = true }
            }
            let status = switch scheduled {
            case 0: uncertain ? "Restart schedule unavailable" : "No automatic restart scheduled"
            case 1: "1 automatic restart scheduled"
            default: "\(scheduled) automatic restarts scheduled"
            }
            lines.append("\(who) · \(count) · \(window) \(time) · \(status)")
            if let wait = waits.first, let owner = owners.first(where: { $0.organizationID == wait.organizationID }),
               owner.accounts.contains(where: { $0.agent == key.kind && $0.name != key.account }),
               checkedSwitches.insert(owner.organizationID).inserted,
               AccountSwitch(owner, in: work.organizations)?.automatic == false {
                lines.append("Automatic account switching is currently off for \(owner.name).")
            }
            if uncertain, scheduled > 0 { incomplete = true }
        }
        if incomplete { lines.append("Some wait details are unavailable.") }
        return lines.joined(separator: "\n")
    }

    /// Map verified host deadlines to the screen's clock. A restart can precede its account reset.
    public static func accountUpdates(_ rows: [Self], now: Date, local: Date) -> [Date] {
        guard now.timeIntervalSince1970 > 0, now < .distantFuture else { return [] }
        var times = Set<Date>()
        for row in rows {
            for stamp in [row.chat.resetsAtMs, row.chat.continuesAtMs] {
                let deadline = Date(timeIntervalSince1970: Double(stamp) / 1000)
                guard deadline > now, deadline < .distantFuture else { continue }
                times.insert(local.addingTimeInterval(deadline.timeIntervalSince(now)))
            }
        }
        guard !times.isEmpty else { return [] }
        return [local] + times.sorted()
    }

    public static func restartExplanation(_ rows: [Self]) -> String? {
        var times = Set<UInt64>()
        var shared = false
        for row in rows where row.canChange {
            guard let time = row.scheduledRestart else { continue }
            if !times.insert(time).inserted { shared = true }
        }
        guard !times.isEmpty else { return nil }
        let message = "At a scheduled restart, the Mac checks for an available account. "
            + "If the turn produced nothing, it resends the original prompt. Otherwise it sends “Continue.”"
        return shared ? message + " Chats scheduled together restart one at a time." : message
    }

    public func confirmsChange(from previous: Self) -> Bool {
        guard previous.canChangeRestart, canChangeRestart, automatic != previous.automatic,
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
        guard canChangeRestart else { return nil }
        if chat.continueAtReset == "off", chat.continuesAtMs == 0 { return "“\(title)” waits for you." }
        guard chat.continueAtReset == "on" else { return nil }
        if chat.continuesAtMs == 0 { return "Automatic restart is on for “\(title)”. No restart is scheduled." }
        guard let restart = scheduledRestart, Date(timeIntervalSince1970: Double(restart) / 1000) > now,
              let time = date(restart, now: now, timeZone: timeZone, locale: locale) else { return nil }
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
        let next = resetTooFar ? Self.resetTooFarReason : scheduledRestart.flatMap(date).map { "Restart scheduled for \($0)" }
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
