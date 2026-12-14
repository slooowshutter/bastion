import Foundation
import BastionKit

// Part 22, card A2207 (CONTRACTS-22.md 7). What Home's Overview shows in the Notion layout
// (testing-ui/app/notion-layout/home.tsx), as plain values read from what the app already holds: the
// Dashboard's state and its "Since you looked", the lines of the page "Needs you" (`NeedsYouEntry`, cards
// A959 and A1712), each workspace with its progress (`WorkState.progress`) and the ports that listen in it
// (`NeedsYouWorkSource.ports`), and the accounts' windows (`UsageSummary`). Nothing new is asked of a host.
// The views are in HomeOverview.swift, HomeOverviewNeeds.swift and HomeOverviewBlocks.swift.

/// The kinds of a line of "Needs you", as the web's `kindLook`: what only the owner can decide (an agent stopped
/// on him), test, or do.
enum HomeNeedKind: CaseIterable, Sendable {
    case decide, test, todo

    var label: String {
        switch self {
        case .decide: "Decide"
        case .test: "Test"
        case .todo: "Do"
        }
    }

    /// The fixed meaning of the tones: orange waits for you, blue is a test, purple a task to do.
    var tone: NotionTone {
        switch self {
        case .decide: .orange
        case .test: .blue
        case .todo: .purple
        }
    }

    init(_ entry: NeedsYouEntry) {
        switch entry {
        case .agent: self = .decide
        case .test: self = .test
        case .todo: self = .todo
        // Card A3003: an item of Chief is a test of a lane, or something to decide.
        case .chief(let item): self = item.item.kind == .test ? .test : .decide
        }
    }
}

/// One workspace of the Overview: where it is, when it was touched last, its progress and the ports that listen
/// in it.
struct HomeWorkspace: Equatable, Identifiable, Sendable {
    let hostID: String
    let hostName: String
    let workspaceID: String
    let name: String
    /// Empty when the host does not list the project.
    let projectID: String
    let project: String
    /// When one of its chats last changed, else when it was made; nil when the app knows neither.
    let touchedMs: UInt64?
    let progress: BNWorkspaceProgress?
    /// The mark of its agents, as the Sidebar's row shows it.
    let mark: AgentDot
    /// The ports that listen in it, the lowest first.
    let ports: [BNListeningPort]
    var branch = ""
    var createdMs: UInt64? = nil

    /// Host and workspace.
    var id: String { NeedsYouStageRow.key(hostID, workspaceID) }
}

/// The workspaces of one project under "Running".
struct HomeRunningProject: Equatable, Identifiable, Sendable {
    let name: String
    let workspaces: [HomeWorkspace]

    var id: String { name }
}

enum HomeOverviewData {
    // MARK: Since you looked

    /// "Since you looked": the changes the Classic Overview counts (`DashboardModel.events`), by kind.
    static func since(_ events: [DashboardEvent]) -> (done: Int, needs: Int, failed: Int) {
        (events.filter { $0.kind == .done }.count, events.filter { $0.kind == .needs }.count, events.filter { $0.kind == .failed }.count)
    }

    /// "1 agent at work", "6 agents at work".
    static func atWork(_ count: Int) -> String {
        count == 1 ? "1 agent at work" : "\(count) agents at work"
    }

    // MARK: Needs you

    /// The lines the short list shows: the first `rows` (all of them once opened), and a line whose answer is on its
    /// way wherever it is, so the line answered stays in the list until the host answers.
    static func shown(_ entries: [NeedsYouEntry], all: Bool, rows: Int, answering: Set<String>) -> [NeedsYouEntry] {
        guard !all else { return entries }
        return entries.enumerated().filter { $0.offset < rows || answering.contains($0.element.id) }.map(\.element)
    }

    /// One tag a kind that has lines, in the order decide, test, do: its count and its word ("7 decide").
    static func kinds(_ entries: [NeedsYouEntry]) -> [(kind: HomeNeedKind, count: Int)] {
        HomeNeedKind.allCases.compactMap { kind in
            let count = entries.filter { HomeNeedKind($0) == kind }.count
            return count > 0 ? (kind, count) : nil
        }
    }

    /// The words of a request in a row, whole: the chat card's title, its box (a command, a path, the input as the
    /// host gave it), the body that goes into a file, and the detail line. `whole` is false for an input the row
    /// does not draw whole: the host cut it, the page "Needs you" does not draw it whole, or it is longer than a row
    /// holds. Its "allow" is then off here, and the row offers the page instead.
    struct Request: Equatable {
        let title: String
        let box: String
        let boxIsCommand: Bool
        let body: String?
        let detail: String?
        let whole: Bool

        /// True when the box is one line and nothing goes into a file: it fits beside the row's words.
        var isShort: Bool { !box.contains("\n") && body == nil }
    }

    @MainActor
    static func request(_ row: ApprovalRow) -> Request {
        let summary = ChatBlockViews.shownSummary(row.summary)
        let parts = [summary.box, summary.body, summary.detail].compactMap { $0 }
        let lines = parts.reduce(0) { $0 + $1.split(separator: "\n", omittingEmptySubsequences: false).count }
        let characters = parts.reduce(0) { $0 + $1.count }
        let fits = lines <= HomeOverviewMetrics.wholeLines && characters <= HomeOverviewMetrics.wholeCharacters
        return Request(
            title: summary.title, box: summary.box, boxIsCommand: summary.boxIsCommand, body: summary.body, detail: summary.detail,
            whole: fits && !summary.inputCut && NeedsYouItem.drawsWhole(row))
    }

    /// The buttons of an approval's row: the chat card's (`NeedsYouItem.buttons`), with its "allow" buttons left out
    /// when the row does not draw the input whole (`request.whole`): then the row offers "Open" on the page.
    @MainActor
    static func buttons(_ item: NeedsYouItem, request: Request?) -> [NeedsYouButton] {
        let all = item.buttons
        guard let request, !request.whole else { return all }
        return all.filter { $0.look == .plain }
    }

    // MARK: Workspaces

    /// Every workspace of `hosts` that is not archived, archiving, restoring or moved away, the one touched last
    /// first; with its agents' mark from `agents` (the Dashboard's, each chat with its rail dot) and its ports.
    @MainActor
    static func workspaces(
        hosts: [WorkHost], agents: [DashboardAgent], ports: @MainActor (_ hostID: String, _ workspaceID: String) -> [BNListeningPort]
    ) -> [HomeWorkspace] {
        var rows: [HomeWorkspace] = []
        for host in hosts {
            let work = WorkController.withoutChief(WorkController.active(host.work))
            let order = WorkspaceList.sections(work).flatMap(\.projects).flatMap(\.rows).map(\.id)
            let byID = Dictionary(work.workspaces.map { ($0.workspaceID, $0) }, uniquingKeysWith: { first, _ in first })
            for id in order {
                guard let workspace = byID[id], NeedsYouWorkState.counts(workspace) else { continue }
                let project = work.projects.first { $0.projectID == workspace.projectID }
                let changed = work.chats.filter { $0.workspaceID == id }.map(\.activeMs).filter { $0 >= DashboardState.knownFrom }.max()
                let made = workspace.createdMs >= DashboardState.knownFrom ? workspace.createdMs : nil
                let dots = agents.filter { $0.hostID == host.chip.id && $0.workspaceID == id }.map { dot(of: $0.status) }
                rows.append(
                    HomeWorkspace(
                        hostID: host.chip.id, hostName: host.chip.name, workspaceID: id, name: workspace.label,
                        projectID: project?.projectID ?? "", project: project?.name ?? "", touchedMs: changed ?? made, progress: work.progress[id],
                        mark: mark(of: workspace, dots: dots), ports: ports(host.chip.id, id), branch: workspace.branch, createdMs: made))
            }
        }
        // The one touched last first; one the app knows no time of last, in the order of the list.
        return rows.enumerated().sorted { a, b in
            switch (a.element.touchedMs, b.element.touchedMs) {
            case (let x?, let y?) where x != y: return x > y
            case (.some, nil): return true
            case (nil, .some): return false
            default: return a.offset < b.offset
            }
        }
        .map(\.element)
    }

    /// The rail's dot of an agent of the Dashboard.
    static func dot(of status: DashboardAgent.Status) -> AgentDot {
        switch status {
        case .running: .working
        case .needsYou: .needsYou
        case .failed: .error
        case .done: .unread
        case .idle: .idle
        }
    }

    /// The mark of a workspace, as the list's (`WorkspaceListView.mark`): a failed setup is an error, one that is
    /// made or moves works, else the dot of its chats.
    static func mark(of workspace: BNWorkspace, dots: [AgentDot]) -> AgentDot {
        switch workspace.state {
        case .failed: .error
        case .creating, .moving: .working
        default: AgentDot.of(workspace: dots)
        }
    }

    /// The stage of a workspace as a tag (`docs/TODO.md` 35, the web's `stageOf`), in the words of
    /// `NeedsYouStageWords`: Merged, In review (or Ready to merge), then who has the ball (Waits on you, Stuck,
    /// Building), else the stage it is at (Idea, Ready for PR), else "In progress".
    static func stage(_ workspace: HomeWorkspace) -> (words: String, tone: NotionTone) {
        let stage = workspace.progress?.stage ?? .unspecified
        let waits = workspace.progress?.waitsOn ?? .unspecified
        switch stage {
        case .merged: return (NeedsYouStageWords.name(stage), .green)
        case .closed: return (NeedsYouStageWords.name(stage), .gray)
        case .inReview, .readyToMerge: return (NeedsYouStageWords.name(stage), .purple)
        default: break
        }
        if workspace.mark == .needsYou || waits == .you { return (waitsOnYou, .orange) }
        if workspace.mark == .error || waits == .stopped { return ("Stuck", .red) }
        if workspace.mark == .working || waits == .working { return (NeedsYouStageWords.name(.building), .blue) }
        switch stage {
        case .idea, .readyForPr: return (NeedsYouStageWords.name(stage), .default)
        default: return ("In progress", .default)
        }
    }

    /// "Waits on you", as `NeedsYouStageWords` says who has the ball.
    private static let waitsOnYou = NeedsYouStageWords.waits(BNWorkspaceProgress.with { $0.waitsOn = .you }, nowMs: 0)

    /// The line beside the stage: the progress's "next", "nothing left" once nothing is; empty with no progress.
    static func next(_ workspace: HomeWorkspace) -> String {
        guard let progress = workspace.progress else { return "" }
        return progress.next.isEmpty ? "nothing left" : progress.next
    }

    /// How long ago, as the web's `agoWords`: "now", "4 min", "2 h", "Sat" within the week, "3 Nov" before.
    static func ago(_ ms: UInt64?, nowMs: UInt64, timeZone: TimeZone) -> String {
        guard let ms else { return "" }
        let minutes = Int((Double(nowMs) - Double(ms)) / 60_000)
        if minutes < 1 { return "now" }
        if minutes < 60 { return "\(minutes) min" }
        if minutes < 1440 { return "\(minutes / 60) h" }
        let date = Date(timeIntervalSince1970: Double(ms) / 1000)
        let locale = Locale(identifier: "en_GB")
        if minutes < 7 * 1440 { return date.formatted(Date.FormatStyle(locale: locale, timeZone: timeZone).weekday(.abbreviated)) }
        return date.formatted(Date.FormatStyle(locale: locale, timeZone: timeZone).day().month(.abbreviated))
    }

    /// "1 running", "2 running": the ports that listen in a workspace.
    static func runs(_ count: Int) -> String { "\(count) running" }

    // MARK: Running

    /// The workspaces with a port that listens, by project (in the order of the one touched last), each project's
    /// workspaces in the same order.
    static func running(_ workspaces: [HomeWorkspace]) -> [HomeRunningProject] {
        let busy = workspaces.filter { !$0.ports.isEmpty }
        var names: [String] = []
        for workspace in busy where !names.contains(projectName(workspace)) { names.append(projectName(workspace)) }
        return names.map { name in HomeRunningProject(name: name, workspaces: busy.filter { projectName($0) == name }) }
    }

    static func projectName(_ workspace: HomeWorkspace) -> String {
        workspace.project.isEmpty ? "Other" : workspace.project
    }

    /// "On 1 Mac", "On 2 Macs": the hosts whose ports are listed.
    static func macs(_ projects: [HomeRunningProject]) -> String {
        let count = Set(projects.flatMap(\.workspaces).map(\.hostID)).count
        return count == 1 ? "On 1 Mac" : "On \(count) Macs"
    }

    /// The name of a port's row: its command, else "Server".
    static func portName(_ port: BNListeningPort) -> String {
        port.command.isEmpty ? "Server" : port.command
    }

    // MARK: Limits

    /// "Personal, Max 20x": the organization and the plan an account is known by.
    static func accountNote(_ account: UsageAccount) -> String {
        [account.organization, account.plan].filter { !$0.isEmpty }.joined(separator: ", ")
    }

    /// The tone of a meter, as the web's: red from 80%, orange from 60%, else the text.
    static func meterTone(_ percent: Int) -> NotionTone? {
        if percent >= HomeOverviewMetrics.meterRedFrom { return .red }
        if percent >= HomeOverviewMetrics.meterOrangeFrom { return .orange }
        return nil
    }
}
