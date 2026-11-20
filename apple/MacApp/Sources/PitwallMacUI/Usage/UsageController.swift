import AppKit
import Combine
import PitwallKit

// Card A35 (lead). The usage joined to a host: what it asks (`usage_query`
// and `limit_history`, CONTRACTS-6.md section 10) and the model that the
// ledger of card A32b draws. The numbers are `UsageBoard` (card A32a).
//
// Card A928: the usage is the Settings window's Usage page now, no longer a
// sheet. "Usage" (⇧⌘U, the command bar, the status bar's item) opens that page;
// the page asks the usage when it shows and draws again when it comes.

@MainActor
public final class UsageController: ObservableObject {
    /// The host that the page asks, with its connection. `nil`: none.
    var host: @MainActor () -> (id: String, connection: Connection)? = { nil }
    /// The names of the workspaces, organizations and chats of that host, by ID.
    var names: @MainActor (_ hostID: String) -> [String: String] = { _ in [:] }
    /// A click on a turn: show its chat.
    var openChat: @MainActor (_ chatID: String) -> Void = { _ in }
    /// Card A42: the chats and the registry of agents of a host, for the
    /// limit lines (`showsLimits`).
    var chatsAndAgents: @MainActor (_ hostID: String) -> (chats: [PWChat], agents: [PWAgent]) = { _ in ([], []) }
    var changed: @MainActor () -> Void = {}
    /// Card A928: opens the Settings window at a page, the app's window (registered at launch). A test gives
    /// its own.
    var openPage: @MainActor (SettingsPageID) -> Void = { SettingsWindowController.open(page: $0) }
    public var now: @MainActor () -> Date = { Date() }
    public var timeZone = TimeZone.current

    /// What the ledger shows. `nil`: the page has not asked yet.
    @Published public private(set) var model: UsageSheetModel?
    /// Card A928: what the top of the page shows, the newest limits and the week's tokens by workspace.
    @Published public private(set) var summary = UsageSummary()
    /// Grows with each ask: an older answer changes nothing.
    private var asked = 0
    private var summaryAsked = 0

    /// `shell`: the window of the app, which held the usage sheet before card A928; nothing goes on it now.
    public init(shell: any AppHost) {}

    /// Card A928: the usage has no sheet: the window's work never waits for one.
    public var hasSheet: Bool { false }

    /// "Usage": the Settings window at its Usage page, which asks the host when it shows (`show`).
    public func open() {
        guard AppModel.usageIsBuilt else { return }
        openPage(.usage)
    }

    /// The page shows: it asks the host for its view (the ledger) and for the summary (the newest limits and
    /// the week by workspace). An ask on its way is not asked again.
    public func show() {
        guard AppModel.usageIsBuilt, model?.isLoading != true else { return }
        if model == nil { model = UsageSheetModel() }
        load()
        loadSummary()
        changed()
    }

    public func send(_ action: UsageSheetAction) {
        guard var next = model else { return }
        switch action {
        case .selectView(let view): next.view = view
        case .selectSplit(let split): next.split = split
        case .selectGrain(let grain): next.grain = grain
        case .selectRange(let range): next.range = range
        case .selectGridSource(let source):
            // The same answers, counted another way: nothing is asked.
            model?.gridSource = source
            changed()
            return
        case .openChat(let chatID):
            openChat(chatID)
            return
        }
        model = next
        load()
        changed()
    }

    /// Asks the host for what the view of the model needs.
    private func load() {
        // Card A42: the names of the agents of each kind, for the lines.
        if let host = host() { model?.kindNames = UsageBoard.kindNames(agents: chatsAndAgents(host.id).agents) }
        guard let wanted = model else { return }
        asked += 1
        let mine = asked
        guard let host = host() else {
            model?.isLoading = false
            model?.error = "No host is connected."
            return
        }
        model?.isLoading = true
        model?.error = ""
        let names = names(host.id)
        let (now, timeZone) = (now(), timeZone)
        let known = chatsAndAgents(host.id)
        let shows = Self.showsLimits(chats: known.chats, agents: known.agents)
        Task {
            let answer = await Self.load(wanted, now: now, timeZone: timeZone, names: names, connection: host.connection, showsLimits: shows)
            guard mine == self.asked, self.model != nil else { return }
            // What the owner picked while the host worked stays.
            var next = answer
            next.gridSource = self.model?.gridSource ?? answer.gridSource
            self.model = next
            self.changed()
        }
    }

    /// Card A928. The summary of the page: the limit samples of the last 7 days (with the rule of
    /// `showsLimits`) and the tokens of those days by workspace. A host that refuses leaves it as it was: the
    /// ledger says why.
    private func loadSummary() {
        guard let host = host() else { return }
        summaryAsked += 1
        let mine = summaryAsked
        let names = names(host.id)
        let toMs = UInt64(max(0, now().timeIntervalSince1970 * 1000))
        let fromMs = toMs > UsageSummary.span ? toMs - UsageSummary.span : 0
        let offset = timeZone.secondsFromGMT(for: now()) / 60
        let known = chatsAndAgents(host.id)
        let shows = Self.showsLimits(chats: known.chats, agents: known.agents)
        let connection = host.connection
        Task {
            var summary = UsageSummary(names: names)
            if let samples = try? await connection.limitHistory(fromMs: fromMs, toMs: toMs) {
                summary.points = samples.samples.filter { shows($0.agent, $0.account) }.map(LimitPoint.init)
            }
            if let report = try? await connection.usageQuery(fromMs: fromMs, toMs: toMs, groupBy: [.workspace], utcOffsetMinutes: offset) {
                summary.workspaces = report.rows.map(UsageRowValue.init)
            }
            guard mine == self.summaryAsked else { return }
            self.summary = summary
            self.changed()
        }
    }

    /// The model of a view with the answers of a host: the rows of
    /// `usage_query` for the keys of `UsageBoard.groupBy`, and the samples
    /// of `limit_history` for the views that `UsageBoard.needsLimits`
    /// names, both for the span that ends at `now`.
    public static func load(_ wanted: UsageSheetModel, now: Date, timeZone: TimeZone, names: [String: String], connection: Connection) async -> UsageSheetModel {
        await load(wanted, now: now, timeZone: timeZone, names: names, connection: connection, showsLimits: { _, _ in true })
    }

    /// Card A42 (CONTRACTS-5.md 18.2): which limit lines the sheet shows.
    /// The limit lines of an account are for a chat with the capability
    /// `limits`. A sample is of a kind (`LimitSample.agent`, "claude" when
    /// empty, 12.1) and an account. It shows when a chat of the host of
    /// that kind and account has `limits`, and when no chat of the host is
    /// of that kind and account (the history of an account whose chats are
    /// gone stays). A chat with no capability at all is of a host of an
    /// older part: a chat of Claude Code there has its limits (part 3).
    public static func showsLimits(chats: [PWChat], agents: [PWAgent]) -> @Sendable (_ kind: String, _ account: String) -> Bool {
        func kind(of chat: PWChat) -> String? {
            let id = chat.agent.isEmpty ? "claude" : chat.agent
            switch agents.first(where: { $0.agentID == id })?.kind {
            case .claude?: return "claude"
            case .codex?: return "codex"
            case .acp?: return "acp"
            case nil: return id == "claude" ? "claude" : nil
            default: return nil
            }
        }
        var named: Set<[String]> = []
        var limited: Set<[String]> = []
        for chat in chats {
            guard let kind = kind(of: chat) else { continue }
            let key = [kind, chat.account]
            named.insert(key)
            let hasLimits = chat.capabilities.isEmpty ? kind == "claude" : chat.capabilities.contains("limits")
            if hasLimits { limited.insert(key) }
        }
        let (shown, known) = (limited, named)
        return { kind, account in
            let key = [kind.isEmpty ? "claude" : kind, account]
            return shown.contains(key) || !known.contains(key)
        }
    }

    /// `load` with the rule of `showsLimits`: a sample that it does not
    /// show is not in `points`.
    public static func load(
        _ wanted: UsageSheetModel, now: Date, timeZone: TimeZone, names: [String: String], connection: Connection,
        showsLimits: @Sendable (_ kind: String, _ account: String) -> Bool
    ) async -> UsageSheetModel {
        var model = wanted
        model.toMs = UInt64(max(0, now.timeIntervalSince1970 * 1000))
        model.fromMs = model.toMs > wanted.range.milliseconds ? model.toMs - wanted.range.milliseconds : 0
        model.utcOffsetMinutes = timeZone.secondsFromGMT(for: now) / 60
        model.names = names
        model.rows = []
        model.points = []
        model.cut = false
        model.error = ""
        do {
            let keys = UsageBoard.groupBy(view: wanted.view, split: wanted.split, grain: wanted.grain)
            if !keys.isEmpty {
                let report = try await connection.usageQuery(fromMs: model.fromMs, toMs: model.toMs, groupBy: keys, utcOffsetMinutes: model.utcOffsetMinutes)
                model.rows = report.rows.map(UsageRowValue.init)
                model.cut = report.cut
            }
            if UsageBoard.needsLimits(wanted.view) {
                let samples = try await connection.limitHistory(fromMs: model.fromMs, toMs: model.toMs)
                model.points = samples.samples.filter { showsLimits($0.agent, $0.account) }.map(LimitPoint.init)
                model.cut = model.cut || samples.cut
            }
        } catch let error as CommandError {
            model.error = error.message
        } catch {
            model.error = "\(error)"
        }
        model.isLoading = false
        return model
    }

    /// The app draws its window again: the usage has nothing on it (card A928: the page draws itself).
    public func render() {}
}
