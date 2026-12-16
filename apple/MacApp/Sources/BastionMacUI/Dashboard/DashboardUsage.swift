import AppKit
import Combine
import BastionKit
import os

// Card A968. What the Dashboard's Usage page shows (testing-ui/app/dashboard/pages/usage.tsx), from the app's own
// data only, and how it asks for it. It reuses card A928's pieces, read as they are: the app's `UsageController`
// (its host, the names of that host's workspaces and chats, its chats and agents for the rule of the limit lines,
// its way to a chat and to the Settings window, and its loading of the ledger), `UsageSummary` (each account's
// windows, their resets and the line of the week) and `UsageLedger` (the limit history and the other views).
//
// It asks once when the page shows and again each time its window becomes key, never on a clock: the limit samples
// of the last 7 days (the accounts and the history), and the selected period's tokens by workspace and by chat. With no app
// (`BastionApp --fixture`) it shows `UsageFixture` and the sample of `DashboardUsageSample`, and asks nothing.

/// One workspace or chat in a single report.
struct DashboardUsageShare: Equatable, Identifiable {
    /// The workspace's or the chat's ID.
    let id: String
    let title: String
    /// Under the title: a chat's workspace. Empty for a workspace.
    var detail = ""
    let tokens: UInt64?
    /// Its share of the day's tokens, in whole percents.
    let share: Int?
    /// The app knows it: a click opens it. A row of a workspace or a chat that is gone opens nothing.
    var opens = true
    let hostID: String
    let value: UsageRowValue
}

/// Everything the page draws.
struct DashboardUsageData: Equatable {
    /// The newest limit samples of the last 7 days, and the names of the host's IDs.
    var summary = UsageSummary()
    /// The Claude accounts of the app's organizations, in their order.
    var accounts: [UsageAccount] = []
    var period = DashboardUsagePeriod.today
    var workspaces = DashboardUsageBreakdown()
    var breakdown: WorkspaceBreakdown?
    var chats = DashboardUsageBreakdown()
    var byWorkspace: [UsageRowValue] { workspaces.rows }
    var byChat: [UsageRowValue] { chats.rows }
    /// The host that answered: a workspace row opens on it.
    var hostID = ""
    var now = Date(timeIntervalSince1970: 0)
    var timeZone = TimeZone.current
    /// An answer is on its way.
    var loadingLimits = false
    var loadingRows = false
    var isLoading: Bool { loadingLimits || loadingRows }
    /// Why the day's tokens could not be read ("No host is connected.", or what the host refused). The limits'
    /// own refusal is the summary's `error`.
    var dayError = ""
    /// Asked at least once: before that, the page says nothing about a day with no tokens.
    var asked = false
    /// Card A974. No app yet, and not the fixture: the page says "Not connected yet", and nothing else.
    var notConnected = false

    var sections: [UsageAccountSection] { summary.sections(accounts: accounts, now: now, timeZone: timeZone) }
    var weekLine: String { summary.weekLine(accounts: accounts, now: now, timeZone: timeZone) }

    /// A968's token preview. Rows without tokens can still have turns or reported cost in the full breakdown.
    static func preview(_ rows: [DashboardUsageShare], limit: Int = 6) -> [DashboardUsageShare] {
        Array(rows.lazy.filter { ($0.tokens ?? 0) > 0 }.prefix(limit))
    }

    var reportInterval: Range<UInt64>?
    var spend: WorkspaceSpend { WorkspaceSpend(rows: workspaces.rows, cut: workspaces.cut) }

    var dayTokens: UInt64? { workspaces.total }
}

/// The page's data and its asks, kept with the Dashboard's model while it lives: a page that shows again asks again.
@MainActor
final class DashboardUsage: ObservableObject {
    @Published private(set) var data = DashboardUsageData()
    /// The ledger under the accounts: the limit history first; its tabs and pickers ask for another view.
    @Published private(set) var ledger = DashboardUsage.history(of: DashboardUsageData())
    /// "5 hours" or "Week": the window each account's card shows in large, as the web's.
    @Published var window = Window.session {
        didSet { if window != oldValue { closeSplit() } }
    }

    enum Window: String, CaseIterable {
        case session, week

        var title: String { self == .session ? "5 hours" : "Week" }
        /// The window of the summary's meters (`UsageSummary.session`, `.week`).
        var key: String { self == .session ? UsageSummary.session : UsageSummary.week }
    }

    private weak var dashboard: DashboardModel?
    /// The app's usage: its host and what it knows of it, and its way to a chat and to Settings. `nil`: no app yet
    /// (card A974: the fixture's sample only where the model says it is the fixture's; else "Not connected yet").
    var usage: @MainActor () -> UsageController? = { nil }
    /// The Claude accounts of the app's organizations (A928's rule).
    var accounts: @MainActor () -> [UsageAccount] = { [] }
    /// A workspace row: shows that workspace in the window, as a click on it in the workspaces list does.
    var openWorkspace: @MainActor (_ hostID: String, _ workspaceID: String) -> Void
    /// "Show in Settings": the Settings window at its Usage page.
    var openSettings: @MainActor () -> Void
    /// The window the page is in: its work shows a workspace. The page tells it.
    weak var hostWindow: NSWindow?
    /// Grows with each ask: an older answer changes nothing.
    private var asks = 0
    private var ledgerAsks = 0
    private var reportAsks = 0
    private var turnOrigin: DashboardWorkspaceTurns.Origin?
    private var modelWorkspaces: [String: ModelWorkspace] = [:]
    let turnsChanged = ObservableObjectPublisher()
    private weak var connection: Connection?
    private weak var switchingApp: AppModel?
    @Published private(set) var switching: [AccountSwitchAction.Target] = []
    @Published private(set) var resetDefaults: [UsageChange<ResetDefault>.Target] = []
    @Published private var resetVisitID = UUID()
    @Published private(set) var waiting: Waiting?
    @Published private var limitOwners: [BNOrganization]?
    private var limitReport: DashboardUsageWarning.Report?
    @Published private(set) var split: WindowSplit?
    private var splitTask: Task<Void, Never>?
    let orderChange = UsageChange<ClaudePreference>()
    let modeEditor = ClaudeModeEditor()
    @Published private var modeID = UUID()
    private(set) var modeReview: ModeVisit?
    let move = DashboardUsageMove()
    @Published private(set) var chosen: UsageChange<ClaudePreference>.Target?

    /// The Dashboard's existing clock redraws the page. Check expiration
    /// against the current clock without asking the host for another reading.
    var warnings: DashboardUsageWarning? {
        guard let dashboard, !dashboard.isFixture, dashboard.registeredApp() != nil else { return nil }
        return DashboardUsageWarning(owners: hostChanged ? nil : limitOwners, report: limitReport,
                                     now: usage()?.now() ?? data.now, zone: data.timeZone, error: data.summary.error)
    }

    struct Waiting: Equatable {
        let machine: String
        let rows: [UsageWaitAction.Target]?

        var summary: String {
            guard let rows else { return "Waiting chats couldn’t be verified on \(machine)." }
            return UsageWait.summary(rows.map(\.policy))
        }
    }

    private func waitHost() -> (origin: DashboardUsageWarning.Report.WaitOrigin, work: WorkState, now: Date)? {
        guard let source = verifiedHost(), source.unambiguous, let app = switchingApp, !app.stopping,
              let stream = app.dashboardGeneration(source.id) else { return nil }
        let matches = app.machineFacts.filter { $0.id == source.id }
        guard matches.count == 1, let fact = matches.first,
              let host = DashboardMachinesSource.readyHost(fact, in: app), host.connection === source.connection,
              let epoch = host.state.epoch, !host.welcomeHostID.isEmpty, host.work == source.work,
              let offset = host.verifiedClockOffset, offset.isFinite else { return nil }
        return (.init(host: source.id, welcome: host.welcomeHostID, stream: stream, epoch: epoch),
                host.work, app.usage.now().addingTimeInterval(offset))
    }

    func waitUpdates(local: Date) -> [Date] {
        guard let rows = waiting?.rows, let first = rows.first, let live = waitHost(),
              first.hostID == live.origin.host, first.connection === connection else { return [] }
        return UsageWait.accountUpdates(rows.map(\.policy), now: live.now, local: local)
    }

    /// The chat stream remains useful even while the limits report is loading.
    /// A reconnect retires the window names until a report from that visit arrives.
    func waitingAccounts(locale: Locale) -> String? {
        guard let rows = waiting?.rows, let first = rows.first, let live = waitHost(),
              first.hostID == live.origin.host, first.connection === connection else { return nil }
        var latest: [LimitPoint] = []
        if !data.loadingLimits, data.summary.error.isEmpty, let report = limitReport,
           report.waitOrigin == live.origin, report.matches(live.work.organizations),
           !report.cut, report.waitWindows.allSatisfy({
               live.now.timeIntervalSince1970 * 1000 - Double($0.tsMs) <= Double(UsageSummary.span)
           }) {
            latest = report.waitWindows
        }
        return UsageWait.accountSummary(rows.map(\.policy), in: live.work, latest: latest,
                                        now: live.now, timeZone: data.timeZone, locale: locale)
    }

    /// A reconnect can replace the connection without changing the machine's ID.
    var hostChanged: Bool {
        guard let usage = usage() else { return connection != nil }
        guard let host = usage.host() else { return !data.hostID.isEmpty }
        return data.hostID != host.id || connection !== host.connection
    }

    /// Organization changes need not change a chat or a usage report.
    /// Follow the existing host stream once, without re-requesting usage.
    func refreshSwitching() {
        let app = dashboard?.registeredApp()
        if switchingApp !== app {
            switchingApp = app
            app?.followChanges { [weak app, weak self] in
                guard let self, let app, self.switchingApp === app else { return }
                self.updateSwitching()
            }
        }
        updateSwitching()
    }

    private func updateSwitching() {
        if let app = switchingApp, usage() === app.usage, data.reportInterval != nil || data.loadingRows,
           hostChanged || !app.work.isConnected(data.hostID) {
            reportAsks += 1
            var stale = data
            stale.loadingRows = false
            stale.reportInterval = nil
            stale.workspaces = DashboardUsageBreakdown()
            stale.breakdown = nil
            stale.chats = DashboardUsageBreakdown()
            stale.dayError = "Reconnect to this Mac and refresh usage."
            data = stale
        }
        let source = verifiedHost()
        let next = source?.switches ?? []
        if switching != next { switching = next }
        let defaults = restartTargets(source)
        if resetDefaults != defaults {
            resetVisitID = UUID()
            resetDefaults = defaults
        }
        let waits = source?.waiting
        if waiting != waits { waiting = waits }
        let owners = source?.work.organizations
        if let limitReport, let owners, !limitReport.matches(owners) { self.limitReport = nil }
        if source == nil, switchingApp?.work.isConnected(data.hostID) != true { limitReport = nil }
        if limitOwners != owners { limitOwners = owners }
        if let target = chosen ?? orderChange.target {
            let current = preference(for: target.policy.account.name)
            orderChange.updated(current)
            if let chosen, chosen != current { self.chosen = nil }
        }
        if let modeReview, modeVisit(for: modeReview.target.policy.account.name) != modeReview { clearMode() }
        if let split, split.request != splitRequest(for: split.request.account) { closeSplit() }
        move.updated(in: self)
        syncDaily()
        turnsChanged.send()
    }

    private struct Source {
        let id: String
        let machine: String
        let unambiguous: Bool
        let connection: Connection
        let work: WorkState

        var switches: [AccountSwitchAction.Target] {
            work.organizations.compactMap { organization in
                guard let policy = AccountSwitch(organization, in: work.organizations) else { return nil }
                return .init(hostID: id, machine: machine, connection: connection, policy: policy)
            }
        }

        var waiting: Waiting {
            let rows = UsageWait.list(in: work)?.map {
                UsageWaitAction.Target(hostID: id, machine: machine, connection: connection, policy: $0)
            }
            return Waiting(machine: machine, rows: rows)
        }
    }

    /// Check the current selection even if a streamed update has not redrawn the row yet.
    func currentSwitches() -> [AccountSwitchAction.Target] { verifiedHost()?.switches ?? [] }

    func currentResetDefault(_ id: String) -> UsageChange<ResetDefault>.Target? {
        restartTargets(verifiedHost()).first { $0.policy.id == id }
    }

    private func restartTargets(_ source: Source?) -> [UsageChange<ResetDefault>.Target] {
        // Protocol 1 omits the preference. Its empty field cannot establish the default.
        guard let source, source.unambiguous, !source.work.organizations.isEmpty, let app = switchingApp, !app.stopping,
              app.pairing.protocolVersion(ofHost: source.id) == Limits.protocolVersion,
              let stream = app.dashboardGeneration(source.id) else { return [] }
        let matches = app.machineFacts.filter { $0.id == source.id }
        guard matches.count == 1, let fact = matches.first, fact.name.utf8.elementsEqual(source.machine.utf8),
              let host = DashboardMachinesSource.readyHost(fact, in: app), host.connection === source.connection,
              let epoch = host.state.epoch, !host.welcomeHostID.isEmpty, host.work.organizations == source.work.organizations
        else { return [] }
        let owners = host.work.organizations
        return owners.compactMap { owner in
            guard let policy = ResetDefault(owner, in: owners) else { return nil }
            return .init(hostID: source.id, machine: source.machine, connection: source.connection,
                         policy: policy, revision: stream, epoch: epoch)
        }
    }

    func preference(for name: String) -> UsageChange<ClaudePreference>.Target? {
        guard let source = verifiedHost(), source.unambiguous, limitOwners == source.work.organizations,
              let app = switchingApp, !app.stopping, let revision = app.dashboardGeneration(source.id),
              let epoch = app.hosts[source.id]?.state.epoch,
              let policy = ClaudePreference(name, in: source.work.organizations),
              policy.owner.accounts.allSatisfy({ OrganizationAccounts.display($0.name) == $0.name }),
              policy.owner.accountChange.isEmpty || ChatAccounts.Change(rawValue: policy.owner.accountChange) != nil
        else { return nil }
        return .init(hostID: source.id, machine: source.machine, connection: source.connection, policy: policy,
                     revision: revision, epoch: epoch)
    }

    struct ResetVisit: Equatable {
        let target: ResetWindowEditor.Target
        let mac: LiveMachineTarget
        let placement: UUID
        let registration: Int
        let forward: Int
        let id: UUID
    }

    /// A record ID identifies the selection. The command must use the verified welcome ID.
    func resetVisit(for first: ResetWindowEditor.Target, checkCover: Bool) -> ResetVisit? {
        guard let dashboard, let board = dashboard.owner?.dashboard, board.model === dashboard,
              let app = switchingApp, let mac = LiveMachineTarget.resolve(first.hostID, in: app),
              mac.connection === first.connection, BastionID.isValid(mac.welcome),
              mac.record.name.utf8.elementsEqual(first.machine.utf8),
              let stream = app.dashboardGeneration(first.hostID), let epoch = app.hosts[first.hostID]?.state.epoch,
              currentResetDefault(first.policy.id) == first, !checkCover || uncovered(in: app) else { return nil }
        let target = ResetWindowEditor.Target(hostID: mac.welcome, machine: first.machine, connection: mac.connection,
                                              policy: first.policy, revision: stream, epoch: epoch)
        return ResetVisit(target: target, mac: mac, placement: board.placement, registration: dashboard.appGeneration,
                          forward: dashboard.forward, id: resetVisitID)
    }

    struct ModeVisit: Equatable {
        let target: ClaudeModeEditor.Target
        let mac: LiveMachineTarget
        let placement: UUID
        let registration: Int
        let forward: Int
        var id: UUID
    }

    func modeVisit(for name: String) -> ModeVisit? {
        guard let first = preference(for: name), first.policy.first, first.policy.owner.createdMs > 0,
              let dashboard, let board = dashboard.owner?.dashboard, board.model === dashboard,
              let app = switchingApp, let mac = LiveMachineTarget.resolve(first.hostID, in: app),
              mac.connection === first.connection, BastionID.isValid(mac.welcome),
              app.pairing.protocolVersion(ofHost: first.hostID) == Limits.protocolVersion,
              mac.record.name.utf8.elementsEqual(first.machine.utf8),
              let host = app.hosts[first.hostID], let epoch = host.state.epoch,
              let stream = app.dashboardGeneration(first.hostID),
              ClaudePreference(name, in: host.work.organizations) == first.policy else { return nil }
        // The record ID locates this Mac in the app. The connection checks its verified welcome ID.
        let target = ClaudeModeEditor.Target(hostID: mac.welcome, machine: first.machine, connection: mac.connection,
                                            policy: first.policy, revision: stream, epoch: epoch)
        return .init(target: target, mac: mac, placement: board.placement, registration: dashboard.appGeneration,
                     forward: dashboard.forward, id: modeID)
    }

    private func currentMode(_ visit: ModeVisit) -> ClaudeModeEditor.Target? {
        guard !orderChange.busy, !orderChange.prepared, move.pending == nil,
              modeVisit(for: visit.target.policy.account.name) == visit,
              let app = switchingApp, uncovered(in: app) else { return nil }
        return visit.target
    }

    func editMode(_ choice: ClaudeModeEditor.Mode?, from visit: ModeVisit) async {
        guard !modeEditor.busy, currentMode(visit) != nil,
              choice == nil || (modeReview == visit && modeEditor.mode(for: visit.target) != nil) else { return }
        orderChange.cancel()
        chosen = nil
        // A second check retires the buttons that offered the earlier revision.
        modeID = UUID()
        var request = visit
        request.id = modeID
        modeReview = request
        let current: @MainActor () -> ClaudeModeEditor.Target? = { [weak self, request] in self?.currentMode(request) }
        if let choice {
            await modeEditor.select(choice, for: request.target, current: current)
        } else {
            await modeEditor.check(request.target, current: current)
        }
    }

    private func clearMode() {
        modeID = UUID()
        modeReview = nil
        modeEditor.clear()
    }

    /// There is one pending order for the page, even when several cards can change it.
    func choose(_ target: UsageChange<ClaudePreference>.Target) async {
        guard move.pending == nil, !modeEditor.busy, !target.policy.first, !orderChange.busy, !orderChange.prepared,
              preference(for: target.policy.account.name) == target else { return }
        clearMode()
        chosen = target
        _ = await orderChange.prepare(target, current: { self.preference(for: target.policy.account.name) })
    }

    func confirm(_ target: UsageChange<ClaudePreference>.Target) async {
        guard chosen == target else { return }
        await orderChange.confirm(current: { self.preference(for: target.policy.account.name) })
    }

    func clearPreference() {
        resetVisitID = UUID()
        clearMode()
        orderChange.updated(nil)
        if chosen != nil { chosen = nil }
    }

    func currentWait(_ target: UsageWaitAction.Target, order: [String]) -> UsageWaitAction.Target? {
        let current = wait(id: target.policy.id, order: order)
        return current == target ? current : nil
    }

    func wait(id: String, order: [String]) -> UsageWaitAction.Target? {
        guard let rows = verifiedHost()?.waiting.rows, rows.map(\.policy.id) == order else { return nil }
        return rows.first { $0.policy.id == id }
    }

    /// Hit testing can trigger layout. Only check for covers when acting, never
    /// when building a SwiftUI row.
    func moveSource(checkCover: Bool) -> DashboardUsageMove.Source? {
        guard let source = verifiedHost(), source.unambiguous, let dashboard, let app = switchingApp,
              !app.stopping, !modeEditor.busy, !orderChange.busy, !orderChange.prepared,
              let owner = dashboard.owner, let board = owner.dashboard, board.model === dashboard,
              !data.loadingLimits, data.summary.error.isEmpty, let report = limitReport,
              let generation = report.generation, report.matches(source.work.organizations),
              let stream = app.dashboardGeneration(source.id),
              let rows = source.waiting.rows, rows == waiting?.rows else { return nil }
        let matches = app.machineFacts.filter { $0.id == source.id }
        guard matches.count == 1, let fact = matches.first,
              let host = DashboardMachinesSource.readyHost(fact, in: app), host.connection === source.connection,
              let epoch = host.state.epoch, !host.welcomeHostID.isEmpty, !host.welcomeHostID.contains(where: \.isWhitespace),
              host.work == source.work else { return nil }
        if checkCover, !uncovered(in: app) { return nil }
        let visit = DashboardUsageMove.Visit(host: host.record, welcome: host.welcomeHostID, epoch: epoch,
                                             generation: generation, stream: stream, app: ObjectIdentifier(app),
                                             registration: dashboard.appGeneration, forward: dashboard.forward,
                                             home: board.isInHome, revision: asks, offset: host.clockOffset, placement: board.placement)
        return .init(visit: visit, work: host.work, rows: rows, report: report,
                     now: app.usage.now().addingTimeInterval(host.clockOffset))
    }

    /// Hit testing while drawing a row would lay out that row again.
    private func uncovered(in app: AppModel) -> Bool {
        guard let dashboard, let owner = dashboard.owner, let board = owner.dashboard,
              board.allowsPresentationAction, let window = board.presentationWindow, !board.view.isHiddenOrHasHiddenAncestor,
              !app.anySheetOpen(), !owner.root.hasSheet, !owner.palette.isOpen, dashboard.activeAtWorkMenu == nil,
              owner.dock.draggedPanel == nil, owner.dock.renaming == nil, window.attachedSheet == nil,
              NSApp.modalWindow == nil, !PageCover.isCovered(board.view) else { return false }
        return true
    }

    private func verifiedHost() -> Source? {
        guard let dashboard, dashboard.page == .usage, !dashboard.isFixture, !dashboard.needsYou.windowHidden,
              let app = dashboard.registeredApp(), switchingApp === app, usage() === app.usage,
              let selected = app.usage.host(), !selected.id.isEmpty, selected.id == data.hostID,
              selected.connection === connection, app.work.currentHostID == selected.id,
              app.work.isConnected(selected.id), app.work.connection(selected.id) === selected.connection,
              let owner = dashboard.owner, owner.work === app.work, !owner.chief.isOn,
              let controller = owner.dashboard, controller.isInHome || controller.isInFront,
              controller.allowsPresentationAction else { return nil }
        let hosts = app.work.hosts()
        let matching = hosts.filter { $0.chip.id == selected.id }
        guard matching.count == 1, let host = matching.first,
              let name = OrganizationAccounts.display(host.chip.name) else { return nil }
        let machine = HomeOrganization.label(name, id: selected.id, duplicate: hosts.count(where: { $0.chip.name == name }) > 1)
        let unique = hosts.count(where: { OrganizationAccounts.display($0.chip.name)?.lowercased() == name.lowercased() }) == 1
        return Source(id: selected.id, machine: machine, unambiguous: unique, connection: selected.connection, work: host.work)
    }

    private static let kept = NSMapTable<DashboardModel, DashboardUsage>.weakToStrongObjects()

    static func presentationChanged(_ dashboard: DashboardModel) {
        guard let usage = kept.object(forKey: dashboard) else { return }
        usage.clearPreference()
        usage.move.updated(in: usage)
    }

    /// The usage of the page of `dashboard`, made once.
    static func of(_ dashboard: DashboardModel) -> DashboardUsage {
        if let usage = kept.object(forKey: dashboard) { return usage }
        let usage = DashboardUsage(dashboard: dashboard)
        kept.setObject(usage, forKey: dashboard)
        return usage
    }

    // The Usage picker and Classic Overview share a period. Notion's Limits block always reports today.
    private var homeDay: DashboardUsage?

    static func forHome(_ dashboard: DashboardModel) -> DashboardUsage {
        let page = of(dashboard)
        if page.data.period == .today { return page }
        if let day = page.homeDay { return day }
        let day = DashboardUsage(dashboard: dashboard)
        day.usage = { [weak page] in page?.usage() }
        day.accounts = { [weak page] in page?.accounts() ?? [] }
        page.homeDay = day
        return day
    }

    var homeLimits: DashboardUsageData {
        let disconnected = DashboardUsageData(notConnected: true)
        guard data.period == .today, !hostChanged else { return disconnected }
        if let app = dashboard?.registeredApp(), usage() === app.usage {
            guard !data.hostID.isEmpty, app.work.isConnected(data.hostID),
                  app.work.connection(data.hostID) === connection else { return disconnected }
        }
        return data
    }

    private init(dashboard: DashboardModel) {
        self.dashboard = dashboard
        openWorkspace = { _, _ in }
        openSettings = {}
        usage = { [weak dashboard] in dashboard?.registeredApp()?.usage }
        accounts = { [weak dashboard] in UsagePageData.accounts(of: dashboard?.registeredApp()) }
        openWorkspace = { [weak self] hostID, workspaceID in
            guard let self, let window = hostWindow, let owner = DashboardWindow.owner(of: window),
                  let board = owner.dashboard, board.model === dashboard, board.presentationWindow === window,
                  board.allowsPresentationAction else { return }
            owner.work?.show(workspaceID: workspaceID, onHost: hostID)
            if board.isDetached { owner.window?.makeKeyAndOrderFront(nil) }
        }
        openSettings = { [weak self] in
            guard self?.dashboard?.owner?.dashboard?.allowsPresentationAction != false else { return }
            if let usage = self?.usage() {
                usage.open()
            } else if let style = self?.dashboard?.style {
                SettingsWindowController.open(page: .usage, style: style)
            }
        }
    }

    // MARK: Asking

    /// The limits and the breakdown have independent lifetimes. Switching period never asks for limits.
    func show() {
        defer { if dashboard?.page == .usage { refreshSwitching() } }
        let controller = usage()
        let host = controller?.host()
        let changed = host?.id != data.hostID || connection !== host?.connection
        guard changed || !data.isLoading else { return }
        clearMode()
        move.clear()
        clearDaily()
        closeSplit()
        resetVisitID = UUID()
        asks += 1
        reportAsks += 1
        let mine = asks
        limitReport = nil
        connection = host?.connection
        if changed { ledgerAsks += 1 }
        let historyAsk = ledgerAsks
        guard let usage = controller else {
            if dashboard?.isFixture == true {
                showSample()
            } else {
                data = DashboardUsageData(notConnected: true)
                ledger = Self.history(of: data)
            }
            return
        }
        var next = DashboardUsageData(accounts: accounts(), period: data.period, now: usage.now(), timeZone: usage.timeZone, asked: true)
        guard let host else {
            next.summary = UsageSummary(error: "No host is connected.")
            next.dayError = next.summary.error
            data = next
            ledger = Self.history(of: next)
            return
        }
        next.hostID = host.id
        next.loadingLimits = true
        next.summary = UsageSummary(points: changed ? [] : data.summary.points, names: usage.names(host.id))
        data = next
        if changed { ledger = Self.history(of: next) }
        let known = usage.chatsAndAgents(host.id)
        let shows = UsageController.showsLimits(chats: known.chats, agents: known.agents)
        let kindNames = UsageBoard.kindNames(agents: known.agents)
        let toMs = UInt64(max(0, next.now.timeIntervalSince1970 * 1000))
        let fromMs = toMs > UsageSummary.span ? toMs - UsageSummary.span : 0
        Task {
            var summary = next.summary
            let owners = self.verifiedHost()?.work.organizations
            let waitOrigin = self.waitHost()?.origin
            var report: DashboardUsageWarning.Report?
            do {
                let generation = await host.connection.chatActionGeneration
                let samples = try await host.connection.limitHistory(fromMs: fromMs, toMs: toMs)
                let visible = samples.samples.filter { shows($0.agent, $0.account) }
                summary.points = visible.map(LimitPoint.init)
                if let owners {
                    report = DashboardUsageWarning.Report(owners: owners, samples: visible, range: fromMs..<toMs, cut: samples.cut)
                    if let generation, await host.connection.chatActionGeneration == generation {
                        report?.generation = generation
                        report?.waitOrigin = waitOrigin
                    }
                }
            } catch {
                summary.points = []
                summary.error = "The limits could not be read: \(AppModel.text(of: error))."
            }
            guard mine == self.asks else { return }
            guard !self.hostChanged else { self.show(); return }
            self.limitReport = report
            self.data.summary = summary
            self.data.loadingLimits = false
            if historyAsk == self.ledgerAsks, self.ledger.view == .limits, self.ledger.range == .week {
                var history = Self.history(of: self.data)
                history.kindNames = kindNames
                self.ledger = history
            }
        }
        loadRows(on: host.connection, now: next.now, timeZone: next.timeZone)
    }

    func selectPeriod(_ period: DashboardUsagePeriod) {
        guard period != data.period else { return }
        data.period = period
        guard !hostChanged, let connection, let usage = usage() else {
            show()
            return
        }
        loadRows(on: connection, now: usage.now(), timeZone: usage.timeZone)
    }

    /// Both groupings use one time span and one connection. Publish both together or neither.
    private func loadRows(on connection: Connection, now: Date, timeZone: TimeZone) {
        clearDaily()
        turnOrigin = nil
        modelWorkspaces = [:]
        reportAsks += 1
        let mine = reportAsks
        var loading = data
        loading.loadingRows = true
        loading.dayError = ""
        loading.reportInterval = nil
        loading.workspaces = DashboardUsageBreakdown()
        loading.breakdown = nil
        loading.chats = DashboardUsageBreakdown()
        data = loading
        let toMs = UInt64(max(0, now.timeIntervalSince1970 * 1000))
        let fromMs = data.period.fromMs(now: now, timeZone: timeZone, toMs: toMs)
        let offset = timeZone.secondsFromGMT(for: now) / 60
        Task {
            let reports: (BNUsageReport, BNUsageReport)
            let loadedGeneration: Int
            let source: DashboardWorkspaceTurns.Source?
            do {
                guard let generation = await connection.chatActionGeneration else { throw ConnectionError.stopped }
                guard mine == self.reportAsks else { return }
                guard !self.hostChanged else { self.show(); return }
                source = self.turnSource(generation: generation)
                let workspaces = try await connection.usageQuery(fromMs: fromMs, toMs: toMs, groupBy: [.workspace], utcOffsetMinutes: offset)
                guard await connection.chatActionGeneration == generation else { throw ConnectionError.stopped }
                guard mine == self.reportAsks else { return }
                guard !self.hostChanged else { self.show(); return }
                let chats = try await connection.usageQuery(fromMs: fromMs, toMs: toMs, groupBy: [.chat], utcOffsetMinutes: offset)
                guard await connection.chatActionGeneration == generation else { throw ConnectionError.stopped }
                reports = (workspaces, chats)
                loadedGeneration = generation
            } catch {
                guard mine == self.reportAsks else { return }
                guard !self.hostChanged else { self.show(); return }
                self.data.dayError = "Usage could not be read: \(AppModel.text(of: error))."
                self.data.loadingRows = false
                return
            }
            guard mine == self.reportAsks else { return }
            guard !self.hostChanged else { self.show(); return }
            var result = self.data
            result.reportInterval = fromMs..<toMs
            result.now = now
            result.timeZone = timeZone
            result.workspaces = DashboardUsageBreakdown(reports.0)
            result.breakdown = WorkspaceBreakdown(rows: result.workspaces.rows, cut: result.workspaces.cut,
                                                  partial: result.workspaces.partial)
            var chats = reports.1.rows.map(UsageRowValue.init)
            // CHAT has no price coverage. Keep the token counts if the host sends unexpected pricing metadata.
            if !reports.1.priceCoverage.isEmpty {
                for index in chats.indices { chats[index].costUsd = 0 }
            }
            result.chats = DashboardUsageBreakdown(rows: chats, cut: reports.1.cut,
                                                  partial: WorkspaceBreakdown.partialTokens(reports.1))
            result.loadingRows = false
            self.turnOrigin = source?.origin
            if let source {
                self.modelWorkspaces = ModelWorkspace.index(source.work, through: toMs)
            }
            self.data = result
            self.dailyGeneration = loadedGeneration
            self.syncDaily()
        }
    }

    /// The fixture's usage (`UsageFixture`, as A928's page shows it with no app) and the day of the sample.
    private func showSample() {
        var next = DashboardUsageData(
            summary: UsageFixture.summary, accounts: UsageFixture.accounts, period: data.period, now: UsageFixture.now, timeZone: UsageFixture.timeZone, asked: true)
        next.summary.workspaces = []
        let day = DashboardUsageSample.day(state: dashboard?.state ?? DashboardState(), period: data.period)
        next.workspaces = DashboardUsageBreakdown(rows: day.workspaces)
        next.chats = DashboardUsageBreakdown(rows: day.chats)
        next.summary.names.merge(day.names) { kept, _ in kept }
        next.hostID = day.hostID
        data = next
        if ledger.view == .limits { ledger = Self.history(of: next) }
    }

    /// The limit history of the week: the ledger's view "Limits", on the samples the page asked.
    static func history(of data: DashboardUsageData) -> UsageSheetModel {
        var model = UsageSheetModel()
        model.view = .limits
        model.range = .week
        model.toMs = UInt64(max(0, data.now.timeIntervalSince1970 * 1000))
        model.fromMs = model.toMs > UsageRange.week.milliseconds ? model.toMs - UsageRange.week.milliseconds : 0
        model.utcOffsetMinutes = data.timeZone.secondsFromGMT(for: data.now) / 60
        model.points = data.summary.points
        model.names = data.summary.names
        model.isLoading = data.loadingLimits
        model.error = data.summary.error
        return model
    }

    /// The start of the day of `now`, in milliseconds.
    static func startOfDay(_ now: Date, timeZone: TimeZone) -> UInt64 {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return UInt64(max(0, calendar.startOfDay(for: now).timeIntervalSince1970 * 1000))
    }

    // MARK: What the owner does

    /// A tab or a picker of the history: that view asked of the host (A928's loading), or the fixture's; a turn of
    /// the view "Turns" opens its chat.
    func send(_ action: UsageSheetAction) {
        guard !hostChanged else { show(); return }
        var next = ledger
        switch action {
        case .selectView(let view): next.view = view
        case .selectSplit(let split): next.split = split
        case .selectGrain(let grain): next.grain = grain
        case .selectRange(let range): next.range = range
        case .selectGridSource(let source):
            ledger.gridSource = source
            return
        case .openChat(let chatID):
            openChat(chatID)
            return
        }
        guard let usage = usage() else {
            var answer = UsageFixture.ledger(next.view, split: next.split, grain: next.grain)
            answer.range = next.range
            answer.gridSource = next.gridSource
            ledger = answer
            return
        }
        guard let host = usage.host() else {
            next.error = "No host is connected."
            ledger = next
            return
        }
        next.isLoading = true
        ledger = next
        ledgerAsks += 1
        let mine = ledgerAsks
        let known = usage.chatsAndAgents(host.id)
        let shows = UsageController.showsLimits(chats: known.chats, agents: known.agents)
        let (now, timeZone, names) = (usage.now(), usage.timeZone, usage.names(host.id))
        Task {
            var answer = await UsageController.load(next, now: now, timeZone: timeZone, names: names, connection: host.connection, showsLimits: shows)
            answer.kindNames = UsageBoard.kindNames(agents: known.agents)
            guard mine == self.ledgerAsks else { return }
            guard !self.hostChanged else { self.show(); return }
            answer.gridSource = self.ledger.gridSource
            self.ledger = answer
        }
    }

    /// A row of the day: its workspace, or its chat, in the window. A row of something that is gone opens nothing.
    func open(_ row: DashboardUsageShare, isChat: Bool) {
        guard row.opens, row.hostID == data.hostID, !hostChanged else { return }
        if isChat {
            openChat(row.id)
        } else {
            if dashboard?.registeredApp() != nil {
                guard workspaceRequest != nil, allWorkspaceRows.contains(row) else { return }
            }
            openWorkspace(data.hostID, row.id)
        }
    }

    /// A chat row, or a turn of the history: the chat shows in its workspace, as a click on it in the list does.
    func openChat(_ chatID: String) {
        if let dashboard, let agent = dashboard.state.all.first(where: { $0.id == chatID && $0.hostID == data.hostID }) {
            dashboard.openChat(agent)
        } else {
            usage()?.openChat(chatID)
        }
    }

    struct SplitRequest: Equatable {
        let account: String
        let host: String
        let machine: String
        let connection: ObjectIdentifier
        let generation: Int
        let revision: Int
        let zone: TimeZone
        let reading: Date
        let query: UsageSplitCosts.Request
    }

    struct WindowSplit: Equatable {
        enum Result: Equatable {
            case costs(UsageSplitCosts)
            case unavailable(String)
        }

        let request: SplitRequest
        var result: Result?
    }

    func splitRequest(for account: String) -> SplitRequest? {
        guard !data.loadingLimits, data.summary.error.isEmpty,
              let report = limitReport, let generation = report.generation,
              let host = verifiedHost(), host.unambiguous, report.matches(host.work.organizations),
              let point = report.latest.first(where: { $0.account.utf8.elementsEqual(account.utf8) && $0.window == window.key }),
              let now = usage()?.now(),
              let query = UsageSplitCosts.Request(point: point, cut: report.cut, in: host.work, now: now)
        else { return nil }
        return SplitRequest(account: account, host: host.id, machine: host.machine,
                            connection: ObjectIdentifier(host.connection), generation: generation, revision: asks,
                            zone: data.timeZone, reading: Date(timeIntervalSince1970: Double(point.tsMs) / 1000), query: query)
    }

    func closeSplit() {
        splitTask?.cancel()
        splitTask = nil
        if split != nil { split = nil }
    }

    /// Only a disclosure press starts the scan. A new reading or selection closes it.
    func openSplit(_ request: SplitRequest) {
        guard split?.request != request, splitRequest(for: request.account) == request, let connection else { return }
        closeSplit()
        split = WindowSplit(request: request)
        splitTask = Task { [weak self] in
            guard await connection.chatActionGeneration == request.generation, !Task.isCancelled,
                  self?.splitRequest(for: request.account) == request else {
                if !Task.isCancelled { self?.closeSplit() }
                return
            }
            let query = request.query
            let answer: WindowSplit.Result
            do {
                let report = try await connection.usageQuery(
                    fromMs: query.fromMs, toMs: query.toMs, groupBy: query.groupBy,
                    utcOffsetMinutes: request.zone.secondsFromGMT(for: request.reading) / 60)
                if report.cut {
                    answer = .unavailable("This report was cut short. Shares are unavailable.")
                } else if report.rows.isEmpty {
                    answer = .unavailable("No reported costs in this window.")
                } else if let costs = UsageSplitCosts(report, request: query) {
                    answer = .costs(costs)
                } else {
                    answer = .unavailable("No complete workspace prices are available for this account and window.")
                }
            } catch {
                let cause = (error as? CommandError).map { String(describing: $0.code) } ?? String(describing: error)
                Logger(subsystem: "com.marclamy.bastion", category: "usage")
                    .error("Workspace costs unavailable: \(cause, privacy: .private)")
                answer = .unavailable("Couldn’t read workspace costs. Check the Mac’s connection and try again.")
            }
            let generation = await connection.chatActionGeneration
            guard !Task.isCancelled, let self else { return }
            guard generation == request.generation, splitRequest(for: request.account) == request else {
                closeSplit()
                return
            }
            split?.result = answer
            splitTask = nil
        }
    }

    /// Classic Overview reads the cached report. Only an explicit request asks for a comparison.
    struct SpendRequest: Equatable {
        let host: String
        let connection: ObjectIdentifier
        let period: DashboardUsagePeriod
        let interval: Range<UInt64>
        let timeZone: TimeZone
        let revision: Int
    }

    var spendRequest: SpendRequest? {
        guard !data.loadingRows, !hostChanged, let connection, let interval = data.reportInterval,
              data.dayError.isEmpty, !data.hostID.isEmpty else { return nil }
        return SpendRequest(host: data.hostID, connection: ObjectIdentifier(connection), period: data.period,
                            interval: interval, timeZone: data.timeZone, revision: reportAsks)
    }

    var workspaceRequest: SpendRequest? {
        guard let request = spendRequest, data.breakdown != nil else { return nil }
        if dashboard?.registeredApp() != nil, verifiedHost() == nil { return nil }
        return request
    }

    // A project or workspace recreated under the same ID cannot inherit the earlier model.
    private struct ModelWorkspace: Equatable {
        let project: String
        let projectCreated: UInt64
        let created: UInt64
        let chief: Bool
        let title: String

        static func index(_ work: WorkState, through end: UInt64) -> [String: Self] {
            let projects = Dictionary(grouping: work.projects, by: \.projectID)
            return Dictionary(grouping: work.workspaces, by: \.workspaceID).compactMapValues { matches in
                guard matches.count == 1, let space = matches.first, BastionID.isValid(space.workspaceID),
                      space.createdMs > 0, space.createdMs < end, space.state == .ready, space.archivedMs == 0,
                      space.moveID.isEmpty, space.movedMs == 0, space.movedToHostID.isEmpty,
                      BastionID.isValid(space.projectID), let owners = projects[space.projectID], owners.count == 1,
                      let project = owners.first, project.createdMs > 0, project.createdMs <= space.createdMs else { return nil }
                if project.chief {
                    guard let home = work.chief.home, home.projectID == project.projectID,
                          home.workspaceID == space.workspaceID, project.kind == .folder else { return nil }
                } else if work.chief.home?.workspaceID == space.workspaceID { return nil }
                return Self(project: project.projectID, projectCreated: project.createdMs, created: space.createdMs,
                            chief: project.chief, title: WorkspaceHeader.title(space))
            }
        }
    }

    func workspaceModelTitles(in period: SpendRequest) -> [String: String] {
        guard !modelWorkspaces.isEmpty, period == workspaceRequest, let visit = turnOrigin?.visit,
              let app = switchingApp, app.usage.timeZone == period.timeZone,
              Self.startOfDay(data.now, timeZone: period.timeZone) == Self.startOfDay(app.usage.now(), timeZone: period.timeZone),
              let current = workspaceHost(generation: visit.generation), current.visit == visit,
              current.visit.welcome.utf8.elementsEqual(visit.welcome.utf8) else { return [:] }
        let live = ModelWorkspace.index(current.host.work, through: period.interval.upperBound)
        return live.filter { modelWorkspaces[$0.key] == $0.value }.mapValues(\.title)
    }

    // Keep the report's original addresses. A workspace or chat created under
    // a reused ID must never inherit an older report, even before the first tap.
    private func workspaceHost(generation: Int) -> (visit: DashboardUsageMove.Visit, host: AppModel.Host)? {
        guard let source = verifiedHost(), let dashboard, let app = switchingApp, !app.stopping,
              let board = dashboard.owner?.dashboard, board.model === dashboard,
              let stream = app.dashboardGeneration(source.id) else { return nil }
        let matches = app.machineFacts.filter { $0.id == source.id }
        guard matches.count == 1, let fact = matches.first,
              let host = DashboardMachinesSource.readyHost(fact, in: app), host.connection === source.connection,
              host.work == source.work, let epoch = host.state.epoch, !host.welcomeHostID.isEmpty else { return nil }
        let visit = DashboardUsageMove.Visit(host: host.record, welcome: host.welcomeHostID, epoch: epoch,
                                            generation: generation, stream: stream, app: ObjectIdentifier(app),
                                            registration: dashboard.appGeneration, forward: dashboard.forward,
                                            home: board.isInHome, revision: reportAsks, offset: host.clockOffset,
                                            placement: board.placement)
        return (visit, host)
    }

    private func turnSource(generation: Int) -> DashboardWorkspaceTurns.Source? {
        guard let (visit, host) = workspaceHost(generation: generation), let app = switchingApp else { return nil }
        let targets = DashboardAgentTarget.targets(app.chat.hosts(), chat: app.chat, fixture: false)
        return .init(
            origin: .init(visit: visit, targets: targets, workspaces: host.work.workspaces, chats: host.work.chats),
            connection: host.connection,
            work: host.work, verifiedOffset: host.verifiedClockOffset)
    }

    private func workspaceSource(for period: SpendRequest) -> (DashboardWorkspaceTurns.Source, DashboardWorkspaceTurns.Origin, AppModel)? {
        guard period == workspaceRequest,
              let app = switchingApp, app.usage.timeZone == period.timeZone,
              Self.startOfDay(data.now, timeZone: period.timeZone) == Self.startOfDay(app.usage.now(), timeZone: period.timeZone),
              let turnOrigin, let generation = dailyGeneration, let source = turnSource(generation: generation),
              source.origin.visit == turnOrigin.visit, source.origin.visit.welcome.utf8.elementsEqual(turnOrigin.visit.welcome.utf8)
        else { return nil }
        return (source, turnOrigin, app)
    }

    func workspaceActivity(in period: SpendRequest) -> [String: WorkspaceUsageActivity] {
        guard let (source, loaded, app) = workspaceSource(for: period), dashboard?.owner?.chat === app.chat,
              let offset = source.verifiedOffset, offset.isFinite,
              app.chat.hosts().first(where: { $0.chip.id == period.host })?.work == source.work else { return [:] }
        let now = app.usage.now().addingTimeInterval(offset)
        return WorkspaceUsageActivity.index(work: source.work, interval: period.interval, hostNow: now) { record in
            source.allowsActivity(record, from: loaded, chat: app.chat)
        }
    }

    func workspaceTurns(_ row: DashboardUsageShare, period: SpendRequest, checkCover: Bool) -> DashboardWorkspaceTurns.Source? {
        guard row.opens, row.hostID == period.host, allWorkspaceRows.contains(row),
              let (source, loaded, app) = workspaceSource(for: period)
        else { return nil }
        var verified = source
        guard verified.allows(row.id, from: loaded, through: period.interval.upperBound, chat: app.chat),
              !checkCover || uncovered(in: app) else { return nil }
        verified.reportOrigin = loaded
        return verified
    }

    // MARK: Daily prices

    @Published private(set) var daily: Daily?
    private var dailyGeneration: Int?
    private var dailyTask: Task<Void, Never>?

    /// Use the loaded period's connection and the current verified account list.
    /// No account lookup or report is requested from here.
    private var dailyTarget: Daily.Target? {
        guard let generation = dailyGeneration, let period = spendRequest,
              let source = verifiedHost(), let dashboard, let app = switchingApp, !app.stopping,
              app.usage.timeZone == period.timeZone, let controller = dashboard.owner?.dashboard,
              controller.model === dashboard else { return nil }
        let matches = app.machineFacts.filter { $0.id == source.id }
        guard matches.count == 1, let fact = matches.first, fact.id.utf8.elementsEqual(source.id.utf8),
              let host = DashboardMachinesSource.readyHost(fact, in: app), host.connection === source.connection,
              let epoch = host.state.epoch, !host.welcomeHostID.isEmpty, !host.welcomeHostID.contains(where: \.isWhitespace),
              let query = DailyAccountSpend.Request(interval: period.interval, timeZone: period.timeZone, work: host.work)
        else { return nil }
        return Daily.Target(spend: period, host: host.record, machine: source.machine, welcome: host.welcomeHostID,
                            generation: generation, epoch: epoch, app: ObjectIdentifier(app), registration: dashboard.appGeneration,
                            forward: dashboard.forward, home: controller.isInHome, query: query)
    }

    var displayedDaily: Daily? {
        guard let daily, daily.target == dailyTarget else { return nil }
        return daily
    }

    private func syncDaily() {
        let target = dailyTarget
        guard daily?.target != target else { return }
        resetDaily(target)
    }

    private func resetDaily(_ target: Daily.Target?) {
        if daily?.target != target { modelVisit = UUID() }
        dailyTask?.cancel()
        dailyTask = nil
        daily = target.map { Daily(target: $0, phase: .closed) }
    }

    private func clearDaily() {
        dailyGeneration = nil
        leaveDaily()
    }

    /// Dropping the view clears its chart. The paired workspace and chat
    /// reports may still be current if a limits read is in progress.
    func leaveDaily() {
        if daily != nil { resetDaily(nil) }
    }

    func closeDaily(_ id: UUID) {
        guard let daily = displayedDaily, daily.id == id else { return }
        resetDaily(daily.target)
    }

    /// A click refreshes only this chart. Each button belongs to one reading,
    /// including when two successive readings otherwise describe the same period.
    func readDaily(_ id: UUID) {
        guard dailyTask == nil, let shown = displayedDaily, shown.id == id, let connection else { return }
        let target = shown.target
        let reading = Daily(target: target, phase: .reading)
        daily = reading
        dailyTask = Task { [weak self] in
            guard !Task.isCancelled, self?.daily?.id == reading.id else { return }
            guard self?.dailyTarget == target else { self?.syncDaily(); return }
            let result: Daily.Phase
            do {
                result = .report(try await connection.dailyAccountSpend(
                    target.query, generation: target.generation, expectedHostID: target.welcome))
            } catch {
                if (error as? CommandError)?.code == .failedPrecondition {
                    result = .failed("The Mac couldn’t provide a complete daily report. Refresh to try again.")
                } else {
                    result = .failed("Couldn’t read daily costs. Check the Mac’s connection and try again.")
                }
            }
            let generation = await connection.chatActionGeneration
            guard let self, !Task.isCancelled, daily?.id == reading.id else { return }
            guard generation == target.generation else { clearDaily(); return }
            guard target == dailyTarget else { syncDaily(); return }
            dailyTask = nil
            daily = Daily(target: target, phase: result)
        }
    }

    enum ModelReport: Equatable {
        case reported(ModelSpend)
        case failed(String)
    }

    // Both charts use the same verified Mac and loaded interval. Reading or closing
    // the daily chart alone should not invalidate a comparison of models.
    private(set) var modelVisit = UUID()

    struct ModelComparison: Equatable {
        let visit: UUID
        fileprivate let target: Daily.Target
        let request: ModelSpendChange.Request
    }

    func comparison(for spend: ModelSpend, period: SpendRequest) -> ModelComparison? {
        guard let target = displayedDaily?.target, target.spend == period,
              let request = ModelSpendChange.Request(
                shown: spend, interval: period.interval, period: period.period == .today ? .previousDay : .rolling,
                zone: period.timeZone)
        else { return nil }
        return ModelComparison(visit: modelVisit, target: target, request: request)
    }

    func spendToolCalls(_ target: Daily.Target, visit: UUID) async throws -> UInt64 {
        func current() -> Bool {
            !Task.isCancelled && visit == modelVisit && target.spend.period == .today
                && displayedDaily?.target == target && data.breakdown != nil
                && switchingApp.map { uncovered(in: $0) } == true
        }
        guard let connection, current() else { throw CancellationError() }
        let count = try await connection.spendToolCalls(
            interval: target.spend.interval, offsetMinutes: target.query.offsetMinutes,
            generation: target.generation, expectedHostID: target.welcome)
        guard await connection.chatActionGeneration == target.generation, current() else { throw CancellationError() }
        return count
    }

    func compareModels(_ shown: ModelComparison) async throws -> ModelSpendChange {
        let target = shown.target
        guard let connection, !Task.isCancelled, shown.visit == modelVisit, displayedDaily?.target == target
        else { throw CancellationError() }
        let result = try await connection.modelSpendChange(
            shown.request, generation: target.generation, expectedHostID: target.welcome)
        guard await connection.chatActionGeneration == target.generation, !Task.isCancelled,
              shown.visit == modelVisit, displayedDaily?.target == target else { throw CancellationError() }
        return result
    }

    /// The extra grouping is read only while the owner has the model list open.
    func modelSpend(_ request: SpendRequest) async -> ModelReport? {
        guard request == spendRequest, let connection, !Task.isCancelled else { return nil }
        let disconnected = ModelReport.failed("Reconnect to this Mac and refresh usage.")
        guard let generation = await connection.chatActionGeneration else { return disconnected }
        guard request == spendRequest, !Task.isCancelled else { return nil }
        let range = request.interval
        let end = Date(timeIntervalSince1970: Double(range.upperBound) / 1000)
        let offset = request.timeZone.secondsFromGMT(for: end) / 60
        do {
            let report = try await connection.usageQuery(fromMs: range.lowerBound, toMs: range.upperBound,
                                                         groupBy: [.model], utcOffsetMinutes: offset)
            guard await connection.chatActionGeneration == generation else { return disconnected }
            guard request == spendRequest, !Task.isCancelled else { return nil }
            return .reported(ModelSpend(report))
        } catch {
            guard request == spendRequest, !Task.isCancelled else { return nil }
            return .failed("Couldn’t load model prices. \(AppModel.text(of: error))")
        }
    }

    enum Comparison: Equatable {
        case change(Double)
        case failed(String)
    }

    func compare(_ request: SpendRequest) async -> Comparison? {
        guard request == spendRequest, let connection, !Task.isCancelled,
              let range = WorkspaceSpend.previous(request.interval, relativeTo: request.period == .today ? .previousDay : .rolling,
                                                  in: request.timeZone) else { return nil }
        let current = data.spend
        guard let total = current.total, total > 0, !current.partial else { return nil }
        let end = Date(timeIntervalSince1970: Double(range.upperBound) / 1000)
        let offset = request.timeZone.secondsFromGMT(for: end) / 60
        do {
            let previous = try await connection.usageQuery(fromMs: range.lowerBound, toMs: range.upperBound,
                                                           groupBy: [.workspace], utcOffsetMinutes: offset)
            guard request == spendRequest, !Task.isCancelled,
                  let fraction = current.change(from: WorkspaceSpend(previous)) else { return nil }
            return .change(fraction)
        } catch {
            guard request == spendRequest, !Task.isCancelled else { return nil }
            return .failed("Comparison unavailable. \(AppModel.text(of: error))")
        }
    }

    // MARK: Rows

    /// The day's workspaces: the app's name of each, "Unknown workspace" for tokens of no workspace the engine
    /// knows, "Deleted workspace" for one that is gone (A928's words).
    var workspaceRows: [DashboardUsageShare] { DashboardUsageData.preview(allWorkspaceRows) }
    var allWorkspaceRows: [DashboardUsageShare] {
        // The ledger's names also include organizations and chats. Only a
        // current, unambiguous workspace can stand in for a live destination.
        let names = verifiedHost().map { source in
            Dictionary(grouping: source.work.workspaces, by: \.workspaceID).compactMapValues { matches -> String? in
                guard matches.count == 1, let workspace = matches.first else { return nil }
                return WorkspaceHeader.title(workspace)
            }
        } ?? data.summary.names
        return data.workspaces.ranked(hostID: data.hostID) { id in
            if id.isEmpty || id == "unknown" { return ("Unknown workspace", "", false) }
            guard let name = names[id] else { return ("Deleted workspace", "", false) }
            return (name, "", true)
        }
    }

    /// The day's chats: the chat's title and its workspace; a chat that is gone says so and opens nothing.
    var chatRows: [DashboardUsageShare] { DashboardUsageData.preview(allChatRows) }
    var allChatRows: [DashboardUsageShare] {
        let names = data.summary.names
        let agents = Dictionary((dashboard?.state.all ?? []).filter { $0.hostID == data.hostID }.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return data.chats.ranked(hostID: data.hostID) { id in
            if let agent = agents[id] {
                let title = names[id] ?? agent.task
                let workspace = names[agent.workspaceID] ?? agent.name
                // A chat named as its workspace (its first task) says it once.
                return (title, workspace == title ? "" : workspace, true)
            }
            // A chat the host still names, with no agent in the Dashboard: Bastion opens it as Settings does.
            if let name = names[id] { return (name, "", true) }
            return (id.isEmpty || id == "unknown" ? "Unknown chat" : "Deleted chat", "", false)
        }
    }
}
