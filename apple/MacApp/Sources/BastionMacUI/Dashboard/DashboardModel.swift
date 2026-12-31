import AppKit
import Combine
import BastionKit
import SwiftUI

// Card A955. What the Dashboard tab shows now: the page in front (kept in the
// app's defaults, in memory anywhere else: `SettingsDefaults`), the app's state
// as `DashboardState`, the theme in front, and Mission Control's filter and
// open lead. The views read it; a click calls one of its actions.

/// Mission Control's one filter (the web's `MissionFilter`): it narrows the curve, the agents and "Needs you".
enum DashboardFilter: String, CaseIterable, Sendable {
    case all, running, needsYou, failed

    var label: String {
        switch self {
        case .all: "All"
        case .running: "Running"
        case .needsYou: "Needs you"
        case .failed: "Failed"
        }
    }

    /// Card A955c. "Needs you" holds the agents that wait for an answer, as the status bar counts them (the web's
    /// also held the failed ones, which have their own filter): every count of "need you" on one screen agrees.
    func matches(_ status: DashboardAgent.Status) -> Bool {
        switch self {
        case .all: true
        case .running: status == .running
        case .needsYou: status == .needsYou
        case .failed: status == .failed
        }
    }
}

/// One mark of "Since you looked": a chat that finished, waits for the owner or failed, at the time it changed.
struct DashboardEvent: Equatable, Identifiable {
    enum Kind: Equatable { case done, needs, failed }

    let id: String
    let kind: Kind
    let atMs: UInt64
}

@MainActor
final class DashboardModel: ObservableObject {
    /// Where the page in front is kept.
    static let pageKey = "bastion.dashboard.page"
    static let workspaceModeKey = "bastion.dashboard.workspaceMode"

    /// Only the Workspaces shortcut uses this preference. Home still opens on Overview.
    var workspaceMode: HomeWorkspaceMode {
        get {
            defaults.string(forKey: Self.workspaceModeKey) == HomeWorkspaceMode.table.rawValue ? .table : .board
        }
        set {
            guard newValue == .board || newValue == .table else { return }
            defaults.set(newValue.rawValue, forKey: Self.workspaceModeKey)
        }
    }

    let style: StyleModel
    private let defaults: UserDefaults
    let savedWorkspaceViews: HomeSavedViews
    let announcements = DashboardAnnouncements()
    let habits = DashboardHabits()
    let talkRoom = MacTalkRoom()
    private(set) var overviewVisit = UUID()
    private var lastOverviewMac: TalkDestination?
    private var pendingTalk: TalkDestination?
    @Published private(set) var look: DashboardLook
    /// Projects can open without a selected project, including when the list is empty.
    @Published private var directProjects = false
    var showingProjects: Bool { directProjects || titleProject != nil }

    var showsProjectOrganizations: Bool {
        layout() == .notion || (page == .overview && showingProjects && !isFixture)
    }

    var offersProjectTools: Bool {
        page == .overview && !isFixture && (layout() == .notion || showingProjects) && owner?.chief.isOn != true
    }

    /// The project opened from the workspace title is local to this visit to Home.
    @Published var titleProject: AgentsProject.ID? {
        didSet {
            guard oldValue != titleProject else { return }
            if directProjects { directProjects = false }
            projectVisitChanged()
        }
    }

    func showProjects() {
        guard page == .overview, !showingProjects else { return }
        directProjects = true
        projectVisitChanged()
    }

    func leaveProjects() {
        if directProjects {
            directProjects = false
            projectVisitChanged()
        } else if titleProject != nil {
            titleProject = nil
        }
    }

    private func projectVisitChanged() {
        retireOverviewTalk()
        activeAtWorkMenu = nil
        needsYou.cancelAdvance()
        announcements.clear()
        if showingProjects {
            for (key, card) in needsYou.shown { forgetNeedsYouShown(key, token: card.token) }
        }
    }

    @Published var artifacts: DashboardArtifacts?
    @Published var page: DashboardPageID {
        didSet {
            if let artifacts {
                artifacts.close()
                self.artifacts = nil
            }
            if oldValue != page {
                retireOverviewTalk(preservingRequest: oldValue == .overview && page == .talks)
                if oldValue == .habits { habits.close() }
                needsYou.cancelAdvance()
                announcements.restart(self)
            }
            activeAtWorkMenu = nil
            if titleProject != nil, page == .overview, oldValue != .overview { return }
            leaveProjects()
            if page != oldValue { defaults.set(page.rawValue, forKey: Self.pageKey) }
        }
    }
    @Published private(set) var state = DashboardState()
    @Published private(set) var agentTargets: [String: DashboardAgentTarget] = [:]
    @Published private(set) var overviewMoments: [String: OverviewLaneMoment] = [:]
    @Published private(set) var chief = AgentsChief()
    weak var activeAtWorkMenu: NSMenu?
    @Published private(set) var now = Date()
    @Published var filter = DashboardFilter.all {
        didSet { if oldValue != filter { overviewVisit = UUID() } }
    }
    @Published private(set) var inboxStarts: [ChatKey: AgentsAction] = [:]
    @Published var setAsideCalls: [ChatKey: AgentsSetAsideCall] = [:]
    @Published var branchUsage: AgentsBranchRead?
    /// The lead whose sub-agents show at its right; `nil`: the first that has some (the web's choice).
    @Published var chosenLead: String?

    /// Reads the app again (the window's controllers, or a test's hosts).
    var read: @MainActor () -> DashboardState = { DashboardState() }
    /// The clock: a picture and a test pin it.
    var clock: @MainActor () -> Date = { Date() }
    var timeZone = TimeZone.current
    var locale = Locale(identifier: "en_US")
    /// Shows a chat in its workspace, as a click on it in the workspaces list does.
    var openChat: @MainActor (DashboardAgent) -> Void = { _ in }
    /// Opens the usage of the app (`PaletteActions.usage`); `nil` where the app has none.
    var openUsage: (@MainActor () -> Void)?
    /// Card A959. What the "Needs you" page keeps of its own (NeedsYouModel.swift).
    let needsYou = NeedsYouModel()
    /// Card A974. The fixture's made-up sample shows only where this is set: the fixture's scene (`--fixture`,
    /// `attachDashboardSample`) and a test's bench. It is never inferred from an app that is not there yet.
    var isFixture = false
    /// The real app, once `SettingsWindowController.register` gave it; nil before. A test gives its own.
    var registeredApp: @MainActor () -> AppModel? = { SettingsWindowController.app }
    /// Grows each time the app is registered: the pages that waited for it read it then.
    @Published private(set) var appGeneration = 0
    /// Card A1002. Grows each time the tab comes forward (its tab clicked, or opened on a page): the pages that ask the
    /// hosts (Ideas, Feedback) ask again.
    @Published private(set) var forward = 0
    /// Part 22, card A2207. How the pages are built now (CONTRACTS-22.md 2.1): the app's "Layout", read at each draw;
    /// a change of it draws the page again at once. A test pins its own, as it pins the clock.
    var layout: @MainActor () -> PageLayout = { AppearanceSettings.current.layout } {
        didSet { knownLayout = layout() }
    }
    /// The layout of the pages at the last change of it.
    private var knownLayout = PageLayout.classic

    init(style: StyleModel, defaults: UserDefaults = SettingsDefaults.app()) {
        self.style = style
        self.defaults = defaults
        savedWorkspaceViews = HomeSavedViews(defaults: defaults)
        look = DashboardLook(style.tokens)
        page = defaults.string(forKey: Self.pageKey).flatMap(DashboardPageID.init(rawValue:)) ?? .overview
        knownLayout = layout()
        NotificationCenter.default.addObserver(self, selector: #selector(styleChanged(_:)), name: StyleModel.didChange, object: style)
        NotificationCenter.default.addObserver(self, selector: #selector(appCame(_:)), name: SettingsWindowController.appRegistered, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(layoutChanged(_:)), name: AppearanceSettings.layoutDidChange, object: nil)
    }

    /// The notice of a change goes to every window. A page whose own layout stays keeps its visit: what it waits for
    /// is still what it shows.
    @objc private func layoutChanged(_ note: Notification) {
        let now = layout()
        if now != knownLayout {
            knownLayout = now
            retireOverviewTalk()
            needsYou.pendingWork = nil
            announcements.restart(self)
        }
        objectWillChange.send()
    }

    @objc private func appCame(_ note: Notification) {
        appRegistered()
    }

    /// Card A974. The app is there now: the pages that showed "Not connected yet" read it.
    func appRegistered() {
        if artifacts != nil {
            artifacts?.close()
            artifacts = DashboardArtifacts(self)
            artifacts?.refresh()
        }
        retireOverviewTalk()
        activeAtWorkMenu = nil
        needsYou.pendingWork = nil
        appGeneration += 1
        announcements.restart(self)
    }

    /// Card A1002. The tab came forward.
    func cameForward() {
        artifacts?.close()
        retireOverviewTalk()
        activeAtWorkMenu = nil
        needsYou.cancelAdvance()
        forward += 1
        announcements.restart(self)
    }

    // MARK: The window (part 22, card A2207)

    /// The window whose Dashboard this is; nil for a model of no window.
    var owner: DockWindowController? {
        NSApplication.shared.windows.lazy.compactMap { $0.windowController as? DockWindowController }.first { $0.dashboard?.model === self }
    }

    /// Leaves Home through the window's responder chain (CONTRACTS-22.md 6.1), as a pick in the Sidebar does before
    /// its workspace shows. Nothing while Home is off.
    func leaveHome() {
        owner?.window?.contentView?.tryToPerform(#selector(HomeActions.leaveHome(_:)), with: nil)
    }

    /// Brings the Sidebar's list forward (the tab of the workspaces), as the menu "Workspaces" does.
    func showWorkspaces() {
        owner?.review?.showWorkspaces()
    }

    @objc private func styleChanged(_ note: Notification) {
        look = DashboardLook(style.tokens)
    }

    /// Reads the app and the clock again; the views draw only what changed.
    func refresh() {
        artifacts?.refresh()
        if page == .overview {
            let current = talkDestination
            if lastOverviewMac != current {
                lastOverviewMac = current
                overviewVisit = UUID()
                objectWillChange.send()
            }
        } else if let pendingTalk, pendingTalk != talkDestination {
            self.pendingTalk = nil
        }
        let next = read()
        let targets = next.leads.isEmpty ? [:] : agentDestinations()
        if targets != agentTargets { agentTargets = targets }
        let threads = AgentsChief.read(next, in: self)
        if threads != chief { chief = threads }
        if next != state { state = next }
        // The host clock can change independently of the chat. Resolve it once
        // here so hovering a dot never walks the connected Macs.
        let moments = page == .overview ? OverviewLaneMoment.readings(next.all, in: self) : [:]
        if moments != overviewMoments { overviewMoments = moments }
        if let branchUsage, !branchUsage.matches(in: self, link: AgentsLink.of(self)) {
            self.branchUsage = nil
        }
        if !setAsideCalls.isEmpty {
            for agent in next.leads where agent.lastTurn?.setAside == true && setAsideCalls[agent.chatKey] != nil {
                setAsideCalls[agent.chatKey] = nil
            }
        }
        refreshInboxStarts()
        if !showingProjects { announcements.refresh(self) }
        // An empty project can disappear without changing any entry in the queue.
        if page == .needsYou, needsYou.projectID != nil, let work = NeedsYouWork.of(self) {
            syncNeedsYouProject(NeedsYouProjects(work.source.hosts()))
        }
        advanceAnsweredQuestion()
        let time = clock()
        // The clock of the page moves by the minute: a draw a second would be for nothing.
        if Int(time.timeIntervalSince1970 / 60) != Int(now.timeIntervalSince1970 / 60) { now = time }
    }

    var nowMs: UInt64 { UInt64(max(0, now.timeIntervalSince1970 * 1000)) }

    // The shortcut only opens the picker. MacTalkRoom still decides which Mac can start a session.
    struct TalkDestination: Equatable {
        let app: ObjectIdentifier
        let placement: UUID
        let home: Bool
        let selected: String?
        let target: LiveMachineTarget?
        let generation: Int?
        let epoch: UInt32?
    }

    var talkDestination: TalkDestination? {
        guard !isFixture, !showingProjects, let app = registeredApp(), !app.stopping,
              let owner, owner.work === app.work, let board = owner.dashboard else { return nil }
        let id = app.work.currentHostID
        return TalkDestination(app: ObjectIdentifier(app), placement: board.placement, home: board.isInHome,
                               selected: id, target: id.flatMap { LiveMachineTarget.resolve($0, in: app) },
                               generation: id.flatMap { app.dashboardGeneration($0) },
                               epoch: id.flatMap { app.hosts[$0]?.state.epoch })
    }

    private func retireOverviewTalk(preservingRequest: Bool = false) {
        overviewVisit = UUID()
        lastOverviewMac = nil
        if !preservingRequest { pendingTalk = nil }
    }

    private func canOpenTalk(_ destination: TalkDestination) -> Bool {
        guard !needsYou.windowHidden, let board = owner?.dashboard,
              board.isInHome || board.isInFront, board.presentationWindow != nil,
              board.allowsPresentationAction, board.canOpenWindow,
              !board.view.isHiddenOrHasHiddenAncestor else { return false }
        return talkDestination == destination
    }

    func openOverviewTalk(_ destination: TalkDestination, visit: UUID) {
        guard page == .overview, visit == overviewVisit, !needsYou.cover.covered,
              canOpenTalk(destination) else { return }
        // The Talks button can mount during the page change.
        pendingTalk = destination
        page = .talks
    }

    func takeOverviewTalk() -> Bool {
        guard let destination = pendingTalk else { return false }
        pendingTalk = nil
        return page == .talks && canOpenTalk(destination)
    }

    // MARK: Mission Control

    /// The count of each filter, over every agent.
    func count(_ filter: DashboardFilter) -> Int {
        state.all.filter { filter.matches($0.status) }.count
    }

    /// The leads the filter keeps: those that match, or that have a sub-agent that does.
    var shownLeads: [DashboardAgent] {
        state.leads.filter { filter.matches($0.status) || $0.children.contains { filter.matches($0.status) } }
    }

    /// The lead whose sub-agents show: the chosen one while the filter keeps it, else the first with
    /// sub-agents, else the first.
    var openLead: DashboardAgent? {
        let leads = shownLeads
        if let chosenLead, let lead = leads.first(where: { $0.id == chosenLead }) { return lead }
        return leads.first { !$0.children.isEmpty } ?? leads.first
    }

    func subAgents(of lead: DashboardAgent) -> [DashboardAgent] {
        lead.children.filter { filter.matches($0.status) }
    }

    /// "Needs you": the agents that wait and those that failed, in the order of the agents.
    var inbox: [DashboardAgent] {
        state.needsYou.filter { filter.matches($0.status) }
    }

    var missedStarts: [DashboardAgent] {
        guard !inboxStarts.isEmpty else { return [] }
        return state.leads.filter { !$0.status.needsOwner && inboxStarts[$0.chatKey] != nil }
    }

    // A failed start can leave the last completed turn and the rail dot unchanged.
    func refreshInboxStarts() {
        var starts: [ChatKey: AgentsAction] = [:]
        if page == .overview, layout() == .classic, !showingProjects, !isFixture,
           filter.matches(.failed), let chat = owner?.chat {
            let link = AgentsLink.of(self)
            if link.chat !== chat { link.chat = chat }
            let rows = Dictionary(grouping: state.all, by: \.id)
            for agent in state.leads where agent.status != .needsYou && agent.status != .running && rows[agent.id]?.count == 1 {
                starts[agent.chatKey] = link.inboxRetry(for: agent, in: self)
            }
        }
        if starts != inboxStarts { inboxStarts = starts }
    }

    /// Card A955c. How many agents need you, as the status bar counts them: the page list, the pill and every block.
    var waitingCount: Int { state.waiting.count }

    /// Card A955c. "1 needs you", "2 need you".
    static func needYou(_ count: Int) -> String { count == 1 ? "1 needs you" : "\(count) need you" }

    /// The window of the curve and the lanes: the last three hours.
    var spanStartMs: UInt64 {
        let span = UInt64(DashboardMetrics.laneSpan * 1000)
        return nowMs > span ? nowMs - span : 0
    }

    /// What happened that the owner has not seen yet: each agent that finished, waits or failed, at the time it
    /// changed, when that time is known and in the last three hours.
    var events: [DashboardEvent] {
        state.all.compactMap { agent in
            guard filter.matches(agent.status), let activity = agent.changedMs else { return nil }
            let at = overviewMoments[agent.id].flatMap { UInt64(exactly: ($0.date.timeIntervalSince1970 * 1000).rounded()) } ?? activity
            guard at >= spanStartMs, at <= nowMs + 60_000 else { return nil }
            switch agent.status {
            case .done: return DashboardEvent(id: agent.id, kind: .done, atMs: at)
            case .needsYou: return DashboardEvent(id: agent.id, kind: .needs, atMs: at)
            case .failed: return DashboardEvent(id: agent.id, kind: .failed, atMs: at)
            case .running, .idle: return nil
            }
        }
    }

    /// Card A955c. The agents with news that the curve of "Since you looked" leaves out: their change is not known in
    /// time, or is older than its three hours. Its counts are the curve's; this says what it leaves.
    var notOnTheCurve: Int {
        let news = state.all.filter { filter.matches($0.status) && [.done, .needsYou, .failed].contains($0.status) }.count
        return max(0, news - events.count)
    }

    // MARK: Words of time

    /// "Thursday 12 November, 2:23 PM": the title of Mission Control.
    var title: String {
        let day = Date.FormatStyle(locale: Locale(identifier: "en_GB"), timeZone: timeZone).weekday(.wide).day().month(.wide)
        return "\(now.formatted(day)), \(clock(of: now))"
    }

    /// "2:23 PM".
    func clock(of date: Date) -> String {
        date.formatted(Date.FormatStyle(locale: locale, timeZone: timeZone).hour(.defaultDigits(amPM: .abbreviated)).minute(.twoDigits))
    }

    /// The web's `span`: "45s", "27m 08s", "2h 05m".
    static func span(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds))
        if s < 60 { return "\(s)s" }
        let m = s / 60
        if m < 60 { return "\(m)m \(String(format: "%02d", s % 60))s" }
        return "\(m / 60)h \(String(format: "%02d", m % 60))m"
    }

    /// How long ago a chat changed: "2m ago", "3h 10m ago"; a day and more: "2 days ago".
    func ago(_ ms: UInt64) -> String {
        let minutes = max(0, Int((Double(nowMs) - Double(ms)) / 60_000))
        if minutes < 1 { return "Just now" }
        if minutes < 60 { return "\(minutes)m ago" }
        if minutes < 1440 { return minutes % 60 == 0 ? "\(minutes / 60)h ago" : "\(minutes / 60)h \(minutes % 60)m ago" }
        let days = minutes / 1440
        return days == 1 ? "Yesterday" : "\(days) days ago"
    }
}
