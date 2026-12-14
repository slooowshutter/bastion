import Foundation
import BastionKit

// Card A1712. What "Needs you" lists beyond the agents that are stopped on the
// owner (CONTRACTS-17.md 10, the web's needs-you.tsx "To test" and "To do"),
// and the workspaces by stage under the list, from the progress the engine
// keeps for each workspace (`WorkState.progress`, CONTRACTS-17.md 7):
//
// - To test: each OPEN test item of every workspace, the oldest first, with
//   its workspace and project and the way to its page: a full address as it
//   is, a path on the workspace's dev server through its listening port, or
//   "Start the dev server" when nothing listens. An item carries no time of its
//   own, so "oldest" is the first time this app saw it, then the oldest
//   workspace, then the order of its file.
// - To do: a workspace whose setup failed, and a machine that needs an update.
// - Workspaces by stage: Ready to merge, Ready for PR, In review, Building and
//   Idea, each with its workspaces and their "next" line.
//
// Everything here is a plain value read from the hosts. What the page does
// with it (the answers, the pin in front) is in NeedsYouTestsModel.swift.

/// What a test item's card shows: the words its answer is about. An answer goes only while the host still lists that
/// very item, open, with these words.
struct NeedsYouTestCard: Equatable, Sendable {
    /// Host, workspace and item.
    let key: String
    let title: String
    let url: String
    let steps: [String]
    let expect: String
    var current: NeedsYouCurrentTest?
}

/// Where a test item's page is.
enum NeedsYouLink: Equatable, Sendable {
    /// No address: the steps say where to look.
    case none
    /// A full http(s) address, opened as it is. `shown` is the address without its scheme, so its domain shows.
    case address(URL, shown: String)
    /// A path on the workspace's dev server, which listens on `port` of its host.
    case page(path: String, port: UInt16)
    /// A path, and nothing listens in the workspace yet.
    case start(path: String)
    /// A path of a workspace that moves: no forward goes to it (CONTRACTS-8.md 7.12).
    case held(path: String)

    /// The word of a full address's button: its path, else its domain.
    static func label(_ url: URL, shown: String) -> String {
        let path = url.path(percentEncoded: false)
        if !path.isEmpty, path != "/" { return path }
        return url.host() ?? shown
    }
}

/// One OPEN test item of a workspace.
struct NeedsYouTest: Equatable, Identifiable, Sendable {
    let hostID: String
    let hostName: String
    let workspaceID: String
    /// The workspace's name.
    let workspace: String
    /// The project of the workspace; empty when the host does not list it.
    let project: String
    /// The chat whose mark the row shows (the workspace's first chat), else the workspace.
    let markID: String
    let item: BNTestItem
    /// Its place in its file.
    let index: Int
    let link: NeedsYouLink
    var current: NeedsYouCurrentTest?

    var id: String { NeedsYouKey.test(hostID, workspaceID, item.id) }
    var card: NeedsYouTestCard {
        NeedsYouTestCard(key: id, title: item.title, url: item.url, steps: item.steps, expect: item.expect, current: current)
    }

    /// The agent's title; an item with none is named by its address.
    var title: String {
        if !item.title.isEmpty { return item.title }
        return item.url.isEmpty ? "Something to test in \(workspace)" : "Test \(item.url)"
    }

    /// An item the page lists: OPEN (an item with no answer of the host is OPEN, CONTRACTS-17.md 7.4.3).
    static func isOpen(_ item: BNTestItem) -> Bool {
        item.answer == .open || item.answer == .unspecified
    }

    /// The tests, the oldest first: the first time this app saw each (`seen`, in ms of the Mac), then their order as
    /// `make` gave them (the oldest workspace first, then the order of its file).
    static func oldestFirst(_ tests: [NeedsYouTest], seen: [String: UInt64]) -> [NeedsYouTest] {
        tests.enumerated().sorted { a, b in
            let x = seen[a.element.id] ?? UInt64.max
            let y = seen[b.element.id] ?? UInt64.max
            return x != y ? x < y : a.offset < b.offset
        }
        .map(\.element)
    }
}

/// A step that only the owner can take.
struct NeedsYouToDo: Equatable, Identifiable, Sendable {
    enum Kind: Equatable, Sendable {
        /// The setup of a workspace failed: the step that failed and the host's error, as the list of workspaces says it.
        case setup(workspaceID: String, cause: String)
        /// A machine whose engine answered "update required" (CONTRACTS-17.md 2.4): the reason line of its row.
        case update(reason: String)
    }

    let hostID: String
    let hostName: String
    let kind: Kind
    /// The workspace's name, or the machine's.
    let name: String
    /// The project of the workspace; empty for a machine.
    let project: String
    /// The chat whose mark the row shows, else the workspace or the machine.
    let markID: String

    var id: String {
        switch kind {
        case .setup(let workspaceID, _): NeedsYouKey.setup(hostID, workspaceID)
        case .update: NeedsYouKey.update(hostID)
        }
    }

    var title: String {
        switch kind {
        case .setup: "The setup of \(name) failed"
        case .update: "\(name) needs an update"
        }
    }

    /// What the row says under the title: the workspace and its project, or where the machine is.
    var place: String {
        switch kind {
        case .setup: [name, project].filter { !$0.isEmpty }.joined(separator: ", ")
        case .update: "A machine of yours"
        }
    }
}

/// A machine of the app, as "To do" reads it.
struct NeedsYouMachine: Equatable, Sendable {
    let id: String
    let name: String
    /// Its engine answered "update required" (`ConnectionState.rejected(.updateRequired)`).
    let needsUpdate: Bool
    /// "Update Bastion on Work Mac.", "Update Bastion on this Mac.": the reason of its row.
    let reason: String
}

/// One workspace under "Workspaces by stage".
struct NeedsYouStageRow: Equatable, Identifiable, Sendable {
    let hostID: String
    let hostName: String
    let workspaceID: String
    let name: String
    let project: String
    let markID: String
    let progress: BNWorkspaceProgress

    var review: WorkSelection?

    var reviewTitle: String? {
        guard review != nil else { return nil }
        switch progress.stage {
        case .readyToMerge: return "Review merge…"
        case .readyForPr: return "Create PR…"
        default: return nil
        }
    }

    var id: String { Self.key(hostID, workspaceID) }
}

/// One stage under "Workspaces by stage", with its workspaces.
struct NeedsYouStageGroup: Equatable, Identifiable, Sendable {
    let stage: BNWorkspaceStage
    let rows: [NeedsYouStageRow]

    var id: Int { stage.rawValue }
}

/// The words of a workspace's progress, as "Needs you" says them.
enum NeedsYouStageWords {
    /// The stages "Workspaces by stage" lists, in its order (CONTRACTS-17.md 10.3). Merged and Closed are done.
    static let order: [BNWorkspaceStage] = [.readyToMerge, .readyForPr, .inReview, .building, .idea]

    /// The stage names of `docs/TODO.md` 35.2.
    static func name(_ stage: BNWorkspaceStage) -> String {
        switch stage {
        case .idea: "Idea"
        case .building: "Building"
        case .readyForPr: "Ready for PR"
        case .inReview: "In review"
        case .readyToMerge: "Ready to merge"
        case .merged: "Merged"
        case .closed: "Closed"
        case .unspecified, .UNRECOGNIZED: ""
        }
    }

    /// True for an Idle workspace whose idle time is past `IDLE_AMBER_AFTER` (CONTRACTS-17.md 6.2).
    static func isLate(_ progress: BNWorkspaceProgress, nowMs: UInt64) -> Bool {
        guard progress.waitsOn == .idle, progress.idleSinceMs > 0, nowMs > progress.idleSinceMs else { return false }
        return Double(nowMs - progress.idleSinceMs) / 1000 >= Limits.idleAmberAfter
    }

    /// Who has the ball, beside the workspace (`docs/TODO.md` 35.3): "Working", "Waits on you", "Waits on GitHub",
    /// "Stopped", "Idle for 2 h"; empty when nobody does.
    static func waits(_ progress: BNWorkspaceProgress, nowMs: UInt64) -> String {
        switch progress.waitsOn {
        case .working: return "Working"
        case .you: return "Waits on you"
        case .github: return "Waits on GitHub"
        case .stopped: return "Stopped"
        case .idle:
            guard progress.idleSinceMs > 0, nowMs > progress.idleSinceMs else { return "Idle" }
            return "Idle for \(NeedsYouWords.span(Double(nowMs - progress.idleSinceMs) / 1000))"
        case .nobody, .unspecified, .UNRECOGNIZED: return ""
        }
    }

    /// How many rows of "left before merge" are not done (an unknown row is never a tick).
    static func left(_ progress: BNWorkspaceProgress) -> Int {
        progress.left.filter { $0.state != .done }.count
    }

    /// "In review · 3 left · next: you test /signup", or "Ready to merge · nothing left": the line above the chat
    /// (CONTRACTS-17.md 9.2), above a test's card.
    static func line(_ progress: BNWorkspaceProgress) -> String {
        let stage = name(progress.stage)
        let left = left(progress)
        guard left > 0 || !progress.next.isEmpty else { return stage.isEmpty ? "Nothing left" : "\(stage) · nothing left" }
        return ([stage, left > 0 ? "\(left) left" : ""] + [progress.next]).filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// Everything the page reads of the hosts' progress at one moment.
struct NeedsYouWorkState: Equatable, Sendable {
    /// Card A3003. Chief's open items of every host, the oldest first (`NeedsYouChief.all`).
    var chief: [NeedsYouChief] = []
    /// The OPEN test items, in the order `make` gives (the oldest workspace first, then the file's order).
    var tests: [NeedsYouTest] = []
    var todos: [NeedsYouToDo] = []
    /// The stages of "Workspaces by stage" that hold a workspace, in their order.
    var stages: [NeedsYouStageGroup] = []
    /// Each workspace's progress, by host and workspace (`NeedsYouStageRow.id`).
    var progress: [String: BNWorkspaceProgress] = [:]

    /// The state of `hosts` (in their order), `machines` and the ports that listen in each workspace (`ports`, by host
    /// and workspace). Only a workspace the host lists, and that is not archived, archiving, restoring or moved away,
    /// counts: a progress alone never does (no event clears the progress of a workspace that was archived while the app
    /// was connected), and after a move both hosts list the workspace, the live copy being the other one.
    @MainActor
    static func make(
        hosts: [WorkHost], machines: [NeedsYouMachine], ports: @MainActor (_ hostID: String, _ workspaceID: String) -> [BNListeningPort],
        canReview: @MainActor (WorkSelection) -> Bool, testApp: AppModel? = nil
    ) -> NeedsYouWorkState {
        var state = NeedsYouWorkState()
        var tests: [(created: UInt64, host: Int, test: NeedsYouTest)] = []
        var stages: [BNWorkspaceStage: [NeedsYouStageRow]] = [:]
        for (hostIndex, host) in hosts.enumerated() {
            let work = WorkController.withoutChief(WorkController.active(host.work))
            // The order of the list of workspaces: each organization, each project, each row.
            let order = WorkspaceList.sections(work).flatMap(\.projects).flatMap(\.rows).map(\.id)
            let byID = Dictionary(work.workspaces.map { ($0.workspaceID, $0) }, uniquingKeysWith: { first, _ in first })
            for id in order {
                guard let workspace = byID[id], Self.counts(workspace) else { continue }
                let name = workspace.label
                let record = work.projects.first { $0.projectID == workspace.projectID }
                let project = record?.name ?? ""
                let mark = work.chats.first { $0.workspaceID == id && $0.parentChatID.isEmpty }?.chatID ?? id
                if workspace.state == .failed {
                    let step = WorkspaceList.stepText(workspace.step)
                    let cause = workspace.error.message.isEmpty ? step : "\(step): \(workspace.error.message)"
                    state.todos.append(
                        NeedsYouToDo(
                            hostID: host.chip.id, hostName: host.chip.name, kind: .setup(workspaceID: id, cause: cause), name: name, project: project,
                            markID: mark))
                }
                guard let progress = work.progress[id] else { continue }
                state.progress[NeedsYouStageRow.key(host.chip.id, id)] = progress
                if NeedsYouStageWords.order.contains(progress.stage) {
                    let selection = WorkSelection(hostID: host.chip.id, workspace: workspace, project: record)
                    let reviewable = (progress.stage == .readyToMerge || progress.stage == .readyForPr)
                        && progress.workspaceID == id && workspace.state == .ready && record?.kind == .git && canReview(selection)
                    stages[progress.stage, default: []].append(
                        NeedsYouStageRow(
                            hostID: host.chip.id, hostName: host.chip.name, workspaceID: id, name: name, project: project, markID: mark,
                            progress: progress, review: reviewable ? selection : nil))
                }
                let listening = ports(host.chip.id, id)
                for (index, item) in progress.tests.enumerated() where NeedsYouTest.isOpen(item) {
                    var test = NeedsYouTest(
                        hostID: host.chip.id, hostName: host.chip.name, workspaceID: id, workspace: name, project: project, markID: mark,
                        item: item, index: index, link: link(item.url, workspace: workspace, ports: listening))
                    if let testApp, let target = NeedsYouCurrentTest(host.chip.id, id, item.id, in: testApp),
                       target.projectCreated == record?.createdMs {
                        var shown = target.request
                        shown.expectedItem = item
                        shown.branch = workspace.branch
                        shown.workspaceCreatedMs = workspace.createdMs
                        shown.projectID = workspace.projectID
                        shown.progressUpdatedMs = progress.updatedMs
                        if target.matches(shown) { test.current = target }
                    }
                    tests.append((workspace.createdMs, hostIndex, test))
                }
            }
        }
        // The oldest workspace first; a test keeps the order of its host, then of its file.
        state.tests = tests.enumerated().sorted { a, b in
            let x = a.element, y = b.element
            if x.created != y.created { return x.created < y.created }
            return a.offset < b.offset
        }
        .map(\.element.test)
        // Keys are unique: an item ID is unique in its file (its index when it has none, CONTRACTS-17.md 7.4.2).
        var seen: Set<String> = []
        state.tests = state.tests.filter { seen.insert($0.id).inserted }
        for machine in machines where machine.needsUpdate {
            state.todos.append(
                NeedsYouToDo(
                    hostID: machine.id, hostName: machine.name, kind: .update(reason: machine.reason), name: machine.name, project: "",
                    markID: machine.id))
        }
        state.stages = NeedsYouStageWords.order.compactMap { stage in stages[stage].map { NeedsYouStageGroup(stage: stage, rows: $0) } }
        state.chief = NeedsYouChief.all(hosts)
        return state
    }

    /// True for a workspace whose items and stage show: not archived, archiving, restoring or moved away.
    static func counts(_ workspace: BNWorkspace) -> Bool {
        switch workspace.state {
        case .archived, .archiving, .restoring, .moved: false
        default: true
        }
    }

    /// Where a test item's page is: a path on the dev server of `workspace` (the port of its block when it listens,
    /// else the lowest port that listens), a full http(s) address, or nothing.
    @MainActor
    static func link(_ url: String, workspace: BNWorkspace, ports: [BNListeningPort]) -> NeedsYouLink {
        if url.hasPrefix("/") {
            if WorkspaceMoveRows.isReadOnly(workspace) { return .held(path: url) }
            let listening = ports.compactMap { UInt16(exactly: $0.port) }
            guard let lowest = listening.first else { return .start(path: url) }
            return .page(path: url, port: listening.first { UInt32($0) == workspace.portBase } ?? lowest)
        }
        let lower = url.lowercased()
        guard lower.hasPrefix("http://") || lower.hasPrefix("https://"), let address = URL(string: url), let host = address.host(), !host.isEmpty,
            let scheme = url.range(of: "://")
        else { return .none }
        return .address(address, shown: String(url[scheme.upperBound...]))
    }
}

extension NeedsYouStageRow {
    /// The key of a workspace of a host.
    static func key(_ hostID: String, _ workspaceID: String) -> String { "\(hostID)|\(workspaceID)" }
}
