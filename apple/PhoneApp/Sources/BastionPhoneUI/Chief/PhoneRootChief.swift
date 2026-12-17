import BastionKit
import SwiftUI

// Card A3011 (CONTRACTS-30.md 11.1). What the root builds for Chief from the
// model: the values of the Chief tab, of a thread and of the level chip, the
// actions of a thread, and the rules of the three stacks that show a chat
// (the phone watches one chat at a time). Pure functions of the model.

extension PhoneRoot {
    // MARK: Chief's place on a host

    /// Chief's workspace on a host: the one of its home, else the workspace
    /// of Chief's project in the lists. Nil: Chief is not open there.
    static func chiefWorkspaceID(of work: WorkState) -> String? {
        if let home = work.chief.home, !home.workspaceID.isEmpty { return home.workspaceID }
        guard let project = work.chiefProject else { return nil }
        return work.workspaces.first { $0.projectID == project.projectID }?.workspaceID
    }

    /// True while a thread of Chief works on any Mac: the mark of the tab twinkles.
    static func chiefWorking(_ hosts: [PhoneHost]) -> Bool {
        hosts.contains { host in host.work.chiefThreads.contains { [.starting, .running, .compacting].contains($0.state) } }
    }

    /// The level chip of a chat of `space`: its level, or nil for Chief's own
    /// workspace and for a plain folder (10.3 rule 5).
    static func levelChip(of space: BNWorkspace, in work: WorkState) -> BNWorkspaceLevel? {
        guard !work.isChiefWorkspace(space.workspaceID), work.projects.first(where: { $0.projectID == space.projectID })?.kind == .git
        else { return nil }
        return WorkspaceLevels.level(space.level)
    }

    // MARK: The three stacks that show a chat

    /// The path of the Chief tab without its threads: a chat opened in
    /// another tab closes them, and what was pushed over them.
    static func withoutThreads(_ path: [PhoneChiefRoute]) -> [PhoneChiefRoute] {
        guard let first = path.firstIndex(where: { if case .thread = $0 { true } else { false } }) else { return path }
        return Array(path[..<first])
    }

    /// The threads of the Chief tab as chat routes, for `pathChanged`: a
    /// thread on screen keeps its chat watched.
    static func chatRoutes(of path: [PhoneChiefRoute]) -> [PhoneLiveRoute] {
        path.compactMap { route in
            if case .thread(let recordID, _) = route { .chat(recordID: recordID, workspaceID: "") } else { nil }
        }
    }

    /// The route over the Chief tab for the chat that a notification opens,
    /// when it is a thread of Chief; nil for a chat of a workspace.
    @MainActor static func chiefThreadRoute(of routes: [PhoneLiveRoute], model: PhoneModel) -> PhoneChiefRoute? {
        guard routes.count == 1, case .chat(let recordID, let workspaceID) = routes[0],
            let host = model.hosts.first(where: { $0.id == recordID }), host.work.isChiefWorkspace(workspaceID),
            model.chatRecordID == recordID, let chatID = model.chat?.chatID
        else { return nil }
        return .thread(recordID: recordID, chatID: chatID)
    }

    /// A thread's screen came back on top (a plan over it closed): the
    /// thread that it shows stays, also when the owner went to another
    /// thread with its tabs; else `chatID` is watched.
    @MainActor static func chiefThreadShown(model: PhoneModel, recordID: String, chatID: String) {
        guard let host = model.hosts.first(where: { $0.id == recordID }) else { return }
        if let watched = model.chat, model.chatRecordID == recordID, host.work.isChiefThread(watched.chatID) { return }
        model.watchChat(chatID, on: recordID)
    }

    // MARK: The Chief tab

    /// The values of the Chief tab: one part for each paired Mac, in the
    /// order of the records, each with its threads newest first once Chief
    /// is open there; `phases` is where `open_chief` is on each.
    static func chiefTabValues(hosts: [PhoneHost], facts: [String: PhoneChatFacts], phases: [String: ChiefOpenPhase], now: Date)
        -> ChiefTabValues
    {
        let first = hosts.first
        return ChiefTabValues(
            hosts: hosts.map { chiefTabHost($0, facts: facts, phase: phases[$0.id], now: now) },
            host: first.map { machine(of: $0.record) } ?? PhoneMachine(name: "", shortName: "", color: PhoneTheme.Color.mute),
            hostMuted: first?.row != nil)
    }

    /// One Mac of the Chief tab.
    static func chiefTabHost(_ host: PhoneHost, facts: [String: PhoneChatFacts], phase: ChiefOpenPhase?, now: Date) -> ChiefTabHost {
        let open = chiefWorkspaceID(of: host.work) != nil
        let shown: ChiefTabPhase
        if open {
            shown = .ready
        } else {
            switch phase {
            case .failed(let words): shown = .failed(words)
            case .older: shown = .older
            case .opening, .opened: shown = .opening
            case nil: shown = host.state == .ready && !host.catchingUp ? .opening : .away
            }
        }
        return ChiefTabHost(
            recordID: host.id, machine: machine(of: host.record), phase: shown,
            threads: open ? host.work.chiefThreads.map { chiefThreadRow($0, in: host.work, facts: facts, now: now, on: host) } : [],
            hostRow: hostRow(of: host), catchingUp: host.catchingUp && host.row == nil)
    }

    /// The record IDs of the Macs where the Chief tab sends `open_chief`:
    /// connected and current, with no home of Chief yet.
    static func chiefToOpen(_ hosts: [PhoneHost]) -> [String] {
        hosts.filter { $0.state == .ready && !$0.catchingUp && $0.row == nil && chiefWorkspaceID(of: $0.work) == nil }.map(\.id)
    }

    /// The row of a thread: its dot, its title, its age, and the line of
    /// what it asks of the owner, the first of: a question of its own
    /// ("Waits for your answer"); its drafts and the plans that wait for
    /// his yes; a message that it holds; a plan that runs, with its tasks
    /// done; else the word of its dot.
    static func chiefThreadRow(
        _ chat: BNChat, in work: WorkState, facts: [String: PhoneChatFacts], now: Date, on host: PhoneHost? = nil
    ) -> ChiefThreadRow {
        let dot = dot(of: chat, facts: facts, on: host)
        let chief = work.chief
        let plans = chief.plans(ofThread: chat.chatID)
        let drafts = chief.drafts(ofThread: chat.chatID).count
        let asking = plans.filter { $0.state == .proposed || PlanWords.waitsForYes($0) }.count
        var detail: String
        var tone: ChiefThreadRow.Tone
        if dot == .needsYou {
            (detail, tone) = ("Waits for your answer", .needsYou)
        } else if drafts + asking > 0 {
            (detail, tone) = (ChiefThreadRow.waiting(drafts: drafts, plans: asking), .needsYou)
        } else if let held = chief.held(ofThread: chat.chatID).first {
            let row = ChiefStripRow.row(held, inItsChat: false)
            (detail, tone) = (held.kind == .send ? "Sending " + row.shortPlace : row.shortPlace, .active)
        } else if let plan = plans.first(where: { $0.state == .running }) {
            let tasks = plan.lanes.flatMap(\.tasks).filter { $0.state != .dropped }
            let done = tasks.filter { $0.state == .done }.count
            (detail, tone) = ("Plan running · \(done) of \(tasks.count) tasks done", .active)
        } else {
            switch dot {
            case .working: (detail, tone) = ("Working", .active)
            case .error: (detail, tone) = ("The last turn failed", .failed)
            case .unread: (detail, tone) = ("New answer", .active)
            case .needsYou, .idle: (detail, tone) = ("Idle", .quiet)
            }
        }
        let nowMs = RetryTicks.ms(now)
        let activeMs = max(chat.activeMs, chat.createdMs)
        return ChiefThreadRow(
            chatID: chat.chatID, title: chat.title.isEmpty ? ChiefThreadRow.untitled : chat.title, state: PhoneAgentState(dot),
            detail: detail, tone: tone, ageSeconds: Int((nowMs > activeMs ? nowMs - activeMs : 0) / 1000))
    }

    // MARK: A thread

    /// The values of the thread on screen: the chat that the model watches,
    /// when it is a thread of Chief on `recordID`, with the head of a
    /// thread and the strip of 10.3 rule 1 at `now`. Nil otherwise.
    @MainActor static func chiefThreadValues(of model: PhoneModel, recordID: String, now: Date) -> ChatValues? {
        guard let host = model.hosts.first(where: { $0.id == recordID }), let workspaceID = chiefWorkspaceID(of: host.work),
            var values = chatValues(of: model, recordID: recordID, workspaceID: workspaceID)
        else { return nil }
        values.thread = true
        values.level = nil
        values.strip = ChiefStripRow.thread(host.work.chief, threadID: values.chatID, nowMs: RetryTicks.ms(now))
        values.tabs = values.tabs.map { tab in
            var tab = tab
            if tab.title == "New chat" { tab.title = ChiefThreadRow.untitled }
            return tab
        }
        return values
    }

    /// True when the thread `chatID` is not on its Mac any more: the screen
    /// says so, with the way back. A host that catches up has not said yet.
    @MainActor static func chiefThreadIsGone(model: PhoneModel, recordID: String, chatID: String) -> Bool {
        guard let host = model.hosts.first(where: { $0.id == recordID }) else { return true }
        return !host.catchingUp && !host.work.isChiefThread(chatID) && !(model.chat.map { host.work.isChiefThread($0.chatID) } ?? false)
    }

    /// The actions of a thread: those of a chat of Chief's workspace on
    /// `recordID` ("+" is a new thread), with Open of a plan's row.
    @MainActor static func chiefThreadActions(
        of model: PhoneModel, recordID: String, back: @escaping @MainActor @Sendable () -> Void,
        openPlan: @escaping @MainActor @Sendable (String) -> Void, hostRow: WorkspacesActions = .none
    ) -> ChatActions {
        let workspaceID = model.hosts.first { $0.id == recordID }.flatMap { chiefWorkspaceID(of: $0.work) }
        var actions = chatActions(of: model, recordID: recordID, workspaceID: workspaceID, back: back, openTerminal: {}, hostRow: hostRow)
        actions.openPlan = openPlan
        return actions
    }
}
