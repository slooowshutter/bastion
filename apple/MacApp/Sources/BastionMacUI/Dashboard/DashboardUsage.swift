import AppKit
import Combine
import BastionKit

// Card A968. What the Dashboard's Usage page shows (testing-ui/app/dashboard/pages/usage.tsx), from the app's own
// data only, and how it asks for it. It reuses card A928's pieces, read as they are: the app's `UsageController`
// (its host, the names of that host's workspaces and chats, its chats and agents for the rule of the limit lines,
// its way to a chat and to the Settings window, and its loading of the ledger), `UsageSummary` (each account's
// windows, their resets and the line of the week) and `UsageLedger` (the limit history and the other views).
//
// It asks once when the page shows and again each time its window becomes key, never on a clock: the limit samples
// of the last 7 days (the accounts and the history), and the day's tokens by workspace and by chat. With no app
// (`BastionApp --fixture`) it shows `UsageFixture` and the sample of `DashboardUsageSample`, and asks nothing.

/// Where the day's tokens of one workspace or one chat went: a row of the page.
struct DashboardUsageShare: Equatable, Identifiable {
    /// The workspace's or the chat's ID.
    let id: String
    let title: String
    /// Under the title: a chat's workspace. Empty for a workspace.
    var detail = ""
    let tokens: UInt64
    /// Its share of the day's tokens, in whole percents.
    let share: Int
    /// The app knows it: a click opens it. A row of a workspace or a chat that is gone opens nothing.
    var opens = true
}

/// Everything the page draws.
struct DashboardUsageData: Equatable {
    /// The newest limit samples of the last 7 days, and the names of the host's IDs.
    var summary = UsageSummary()
    /// The Claude accounts of the app's organizations, in their order.
    var accounts: [UsageAccount] = []
    /// The rows of `usage_query` for today, by workspace and by chat (`UsageRowValue.keys` holds the ID).
    var byWorkspace: [UsageRowValue] = []
    var byChat: [UsageRowValue] = []
    /// The host that answered: a workspace row opens on it.
    var hostID = ""
    var now = Date(timeIntervalSince1970: 0)
    var timeZone = TimeZone.current
    /// An answer is on its way.
    var isLoading = false
    /// Why the day's tokens could not be read ("No host is connected.", or what the host refused). The limits'
    /// own refusal is the summary's `error`.
    var dayError = ""
    /// Asked at least once: before that, the page says nothing about a day with no tokens.
    var asked = false
    /// Card A974. No app yet, and not the fixture: the page says "Not connected yet", and nothing else.
    var notConnected = false

    var sections: [UsageAccountSection] { summary.sections(accounts: accounts, now: now, timeZone: timeZone) }
    var weekLine: String { summary.weekLine(accounts: accounts, now: now, timeZone: timeZone) }

    /// The day's tokens, by workspace or by chat: the most first, each with its share of the day, at most `limit`.
    /// A row whose tokens no agent reported is left out; a total of nothing has no rows.
    static func shares(_ rows: [UsageRowValue], limit: Int = 6, make: (_ id: String) -> (title: String, detail: String, opens: Bool)) -> [DashboardUsageShare] {
        let counted = rows.compactMap { row -> (id: String, tokens: UInt64)? in
            guard let id = row.keys.first, let tokens = row.tokens, tokens > 0 else { return nil }
            return (id, tokens)
        }
        let total = Double(counted.reduce(0) { $0 + $1.tokens })
        guard total > 0 else { return [] }
        return counted.sorted { ($0.tokens, $1.id) > ($1.tokens, $0.id) }.prefix(limit).map { row in
            let made = make(row.id)
            return DashboardUsageShare(
                id: row.id, title: made.title, detail: made.detail, tokens: row.tokens, share: Int((Double(row.tokens) / total * 100).rounded()),
                opens: made.opens)
        }
    }

    /// The day's tokens in all, of every row reported: `nil` when none was.
    var dayTokens: UInt64? {
        let counted = byWorkspace.compactMap(\.tokens)
        return counted.isEmpty ? nil : counted.reduce(0, +)
    }
}

/// The page's data and its asks, kept with the Dashboard's model while it lives: a page that shows again asks again.
@MainActor
final class DashboardUsage: ObservableObject {
    @Published private(set) var data = DashboardUsageData()
    /// The ledger under the accounts: the limit history first; its tabs and pickers ask for another view.
    @Published private(set) var ledger = DashboardUsage.history(of: DashboardUsageData())
    /// "5 hours" or "Week": the window each account's card shows in large, as the web's.
    @Published var window = Window.session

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

    private static let kept = NSMapTable<DashboardModel, DashboardUsage>.weakToStrongObjects()

    /// The usage of the page of `dashboard`, made once.
    static func of(_ dashboard: DashboardModel) -> DashboardUsage {
        if let usage = kept.object(forKey: dashboard) { return usage }
        let usage = DashboardUsage(dashboard: dashboard)
        kept.setObject(usage, forKey: dashboard)
        return usage
    }

    private init(dashboard: DashboardModel) {
        self.dashboard = dashboard
        openWorkspace = { _, _ in }
        openSettings = {}
        usage = { [weak dashboard] in dashboard?.registeredApp()?.usage }
        accounts = { [weak dashboard] in UsagePageData.accounts(of: dashboard?.registeredApp()) }
        openWorkspace = { [weak self] hostID, workspaceID in
            guard let owner = self?.hostWindow?.windowController as? DockWindowController else { return }
            owner.work?.show(workspaceID: workspaceID, onHost: hostID)
        }
        openSettings = { [weak self] in
            if let usage = self?.usage() {
                usage.open()
            } else if let style = self?.dashboard?.style {
                SettingsWindowController.open(page: .usage, style: style)
            }
        }
    }

    // MARK: Asking

    /// The page shows, or its window became key: one ask for the limits of the week and for the day's tokens by
    /// workspace and by chat. An ask on its way is not asked again. With no app, the fixture's numbers.
    func show() {
        guard !data.isLoading else { return }
        guard let usage = usage() else {
            // Card A974: the sample only for the fixture's model; with no app, nothing made up.
            if dashboard?.isFixture == true {
                showSample()
            } else {
                data = DashboardUsageData(notConnected: true)
                ledger = Self.history(of: data)
            }
            return
        }
        asks += 1
        let mine = asks
        var next = DashboardUsageData(accounts: accounts(), now: usage.now(), timeZone: usage.timeZone, isLoading: true, asked: true)
        guard let host = usage.host() else {
            next.isLoading = false
            next.summary = UsageSummary(error: "No host is connected.")
            next.dayError = "No host is connected."
            data = next
            ledger = Self.history(of: next)
            return
        }
        next.hostID = host.id
        next.summary = UsageSummary(points: data.hostID == host.id ? data.summary.points : [], names: usage.names(host.id))
        data = next
        let known = usage.chatsAndAgents(host.id)
        let shows = UsageController.showsLimits(chats: known.chats, agents: known.agents)
        let kindNames = UsageBoard.kindNames(agents: known.agents)
        let connection = host.connection
        let toMs = UInt64(max(0, next.now.timeIntervalSince1970 * 1000))
        let fromMs = toMs > UsageSummary.span ? toMs - UsageSummary.span : 0
        let dayFromMs = Self.startOfDay(next.now, timeZone: next.timeZone)
        let offset = next.timeZone.secondsFromGMT(for: next.now) / 60
        Task {
            var answer = next
            do {
                let samples = try await connection.limitHistory(fromMs: fromMs, toMs: toMs)
                answer.summary.points = samples.samples.filter { shows($0.agent, $0.account) }.map(LimitPoint.init)
            } catch {
                answer.summary.points = []
                answer.summary.error = "The limits could not be read: \(AppModel.text(of: error))."
            }
            do {
                let workspaces = try await connection.usageQuery(fromMs: dayFromMs, toMs: toMs, groupBy: [.workspace], utcOffsetMinutes: offset)
                let chats = try await connection.usageQuery(fromMs: dayFromMs, toMs: toMs, groupBy: [.chat], utcOffsetMinutes: offset)
                answer.byWorkspace = workspaces.rows.map(UsageRowValue.init)
                answer.byChat = chats.rows.map(UsageRowValue.init)
            } catch {
                answer.dayError = "The day’s tokens could not be read: \(AppModel.text(of: error))."
            }
            answer.isLoading = false
            guard mine == self.asks else { return }
            self.data = answer
            // The history is the week's limits as they came, unless the owner chose another view meanwhile.
            if self.ledger.view == .limits, self.ledger.range == .week {
                var history = Self.history(of: answer)
                history.kindNames = kindNames
                self.ledger = history
            }
        }
    }

    /// The fixture's usage (`UsageFixture`, as A928's page shows it with no app) and the day of the sample.
    private func showSample() {
        var next = DashboardUsageData(
            summary: UsageFixture.summary, accounts: UsageFixture.accounts, now: UsageFixture.now, timeZone: UsageFixture.timeZone, asked: true)
        next.summary.workspaces = []
        let day = DashboardUsageSample.day(state: dashboard?.state ?? DashboardState())
        next.byWorkspace = day.workspaces
        next.byChat = day.chats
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
        model.isLoading = data.isLoading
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
            answer.gridSource = self.ledger.gridSource
            self.ledger = answer
        }
    }

    /// A row of the day: its workspace, or its chat, in the window. A row of something that is gone opens nothing.
    func open(_ row: DashboardUsageShare, isChat: Bool) {
        guard row.opens else { return }
        if isChat {
            openChat(row.id)
        } else {
            openWorkspace(data.hostID, row.id)
        }
    }

    /// A chat row, or a turn of the history: the chat shows in its workspace, as a click on it in the list does.
    func openChat(_ chatID: String) {
        if let dashboard, let agent = dashboard.state.all.first(where: { $0.id == chatID }) {
            dashboard.openChat(agent)
        } else {
            usage()?.openChat(chatID)
        }
    }

    // MARK: Rows

    /// The day's workspaces: the app's name of each, "Unknown workspace" for tokens of no workspace the engine
    /// knows, "Deleted workspace" for one that is gone (A928's words).
    var workspaceRows: [DashboardUsageShare] {
        let names = data.summary.names
        return DashboardUsageData.shares(data.byWorkspace) { id in
            if id.isEmpty || id == "unknown" { return ("Unknown workspace", "", false) }
            guard let name = names[id] else { return ("Deleted workspace", "", false) }
            return (name, "", true)
        }
    }

    /// The day's chats: the chat's title and its workspace; a chat that is gone says so and opens nothing.
    var chatRows: [DashboardUsageShare] {
        let names = data.summary.names
        let agents = Dictionary((dashboard?.state.all ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return DashboardUsageData.shares(data.byChat) { id in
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
