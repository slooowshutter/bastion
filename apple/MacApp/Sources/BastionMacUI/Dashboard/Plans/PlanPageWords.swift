import BastionKit
import Foundation

// Card A3004 (CONTRACTS-30.md 10.5). The words of the page "Plans" that are
// the Mac's own: its head, its empty state, what a refused command says, and
// what an assistive app reads of each box. The words of a plan's states, of
// the yes and of a step are `PlanWords`', shared with the iPhone.

@MainActor
enum PlanPageWords {
    static func count(_ n: Int) -> String { n == 1 ? "1 plan" : "\(n) plans" }
    static let from = "From Chief, on every Mac"
    static let reading = "Reading the plans…"
    static let readingText = "Each connected Mac is asked for the plans of Chief it keeps."
    static let emptyTitle = "No plans yet"
    static let emptyText =
        "Ask Chief for several things at once, and it lays them out here as lanes of tasks, with the reviews and the tests between them. Nothing starts before your yes."
    static let openChief = "Open Chief"
    static let notTasks = "Not tasks"
    static let cost = "Cost"

    // What a refused command says, before the host's words.
    static let notStarted = "The plan did not start"
    static let notGoneOn = "The plan did not go on"
    static let notDropped = "The task was not dropped"
    static let notSwitched = "The step was not switched"
    static let notAnswered = "The answer was not sent"
    static let laneNotStopped = "The lane was not stopped"
    static let planNotStopped = "The plan was not stopped"

    static let stop = "Stop"
    static let stopPlan = "Stop the plan"
    static let starting = "Starting…"
    static let stopping = "Stopping…"
    static let send = "Answer"
    static let answerPlaceholder = "Your answer"
    static let nothingToStart = "Every task is dropped: nothing is left to run."

    /// The host's words as a sentence: with its stop at the end.
    nonisolated static func sentence(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let last = trimmed.last else { return trimmed }
        return ".!?…".contains(last) ? trimmed : trimmed + "."
    }

    /// Why Start is off: the host is not connected. `nil`: it takes a click.
    static func startOff(_ plan: BNPlan, hostName: String, ready: Bool) -> String? {
        if !ready { return "\(hostName) is not connected." }
        let lanes = plan.lanes
        if plan.state == .proposed, !lanes.isEmpty, lanes.allSatisfy({ $0.state == .dropped || $0.tasks.allSatisfy { $0.state == .dropped } }) {
            return nothingToStart
        }
        return nil
    }

    /// The line under Start of each task that waits for an answer: "2 waits for your answer to 9". Only its lane
    /// waits; the plan can start.
    nonisolated static func waitLines(_ layout: PlanLayout) -> [String] {
        layout.columns.flatMap(\.boxes).flatMap { box -> [PlanLayout.TaskLine] in
            switch box.kind {
            case .task(let line): [line]
            case .queue(let lines): lines
            case .step: []
            }
        }
        .filter { !$0.waits.isEmpty && $0.task.state != .dropped }
        .map { "\($0.number) \($0.waits)" }
    }

    /// The meta line over the title: its state, when Chief made it, when it started or ended.
    static func meta(_ plan: BNPlan, in model: DashboardModel) -> String {
        var parts = [PlanWords.waitsForYes(plan) ? waitsForYes : PlanWords.word(plan.state).label]
        if plan.createdMs > 0 {
            parts.append(DashboardDates.long(Int64(min(plan.createdMs, UInt64(Int64.max))), in: model))
        }
        switch plan.state {
        case .running where plan.startedMs > 0: parts.append("Started \(lower(model.ago(plan.startedMs)))")
        case .done, .stopped: if plan.endedMs > 0 { parts.append("Ended \(lower(model.ago(plan.endedMs)))") }
        default: break
        }
        return parts.joined(separator: " · ")
    }

    /// A plan that Chief changed after the yes, in the list and over its title.
    static let waitsForYes = "Waits for your yes"

    /// The line under "Chief changed the plan": when, and what waits.
    static func changed(_ plan: BNPlan, in model: DashboardModel) -> String {
        let waiting = plan.lanes.filter { PlanWords.waitsForYes($0, of: plan) }.map(\.title)
        let when = plan.changedMs > 0 ? "\(model.ago(plan.changedMs)). " : ""
        guard !waiting.isEmpty else { return "\(when)The lanes that started go on." }
        let names = list(waiting)
        return "\(when)The lanes that started go on; \(names) \(waiting.count == 1 ? "waits" : "wait") for your yes."
    }

    /// The facts of a row of the list: "3 lanes · 7 tasks".
    nonisolated static func facts(_ plan: BNPlan) -> String {
        let lanes = plan.lanes.filter { $0.state != .dropped }.count
        let tasks = plan.lanes.flatMap(\.tasks).filter { $0.state != .dropped }.count
        return "\(lanes) \(lanes == 1 ? "lane" : "lanes") · \(tasks) \(tasks == 1 ? "task" : "tasks")"
    }

    /// Under a lane's title: its project, "Queue" for a queue, and its PR ("PR #181") or the one it will open.
    nonisolated static func laneMeta(_ lane: BNPlanLane, project: String) -> String {
        var parts: [String] = []
        if !project.isEmpty { parts.append(project) }
        if lane.queue { parts.append("Queue") }
        parts.append(pullRequest(lane.pullRequestURL) ?? "1 PR")
        return parts.joined(separator: " · ")
    }

    /// "PR #181" of a PR's address, or the host of another that `ChiefLinks` takes; `nil` for none, and for one that
    /// it refuses (card A3012).
    nonisolated static func pullRequest(_ address: String) -> String? {
        ChiefLinks.pullRequest(address)?.label
    }

    /// Under a task: its project, its agent and its model, those it has.
    nonisolated static func taskMeta(project: String, agent: String, model: String) -> String {
        [project, agent, model].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// The count of a queue's states: "1 done · 1 running · 2 waiting".
    nonisolated static func queueStates(_ lines: [PlanLayout.TaskLine]) -> String {
        var order: [String] = []
        var counts: [String: Int] = [:]
        for line in lines {
            let label = PlanWords.word(line.task.state).label.lowercased()
            if counts[label] == nil { order.append(label) }
            counts[label, default: 0] += 1
        }
        return order.map { "\(counts[$0] ?? 0) \($0)" }.joined(separator: " · ")
    }

    /// "Review by Codex" with the name of the step's agent on the host; "Review by another agent" with none.
    nonisolated static func stepTitle(_ step: BNPlanStep, agents: [BNAgent]) -> String {
        guard step.kind == .review, !step.agent.isEmpty else { return PlanWords.title(of: step) }
        return PlanWords.title(of: step, agentName: AgentKinds.name(ofAgent: step.agent, in: agents))
    }

    // MARK: What an assistive app reads

    /// A task's box: "task 4, Start a workspace, size M, running", and what it waits for.
    nonisolated static func spoken(_ line: PlanLayout.TaskLine) -> String {
        var parts = ["task \(line.number)", line.task.title]
        if !line.task.size.isEmpty { parts.append("size \(line.task.size)") }
        parts.append(PlanWords.word(line.task.state).label.lowercased())
        if !line.waits.isEmpty { parts.append(line.waits) }
        return parts.joined(separator: ", ")
    }

    /// A queue's box: "queue of 4 tasks: task 1, …; task 2, …".
    nonisolated static func spoken(queue lines: [PlanLayout.TaskLine]) -> String {
        "queue of \(lines.count) \(lines.count == 1 ? "task" : "tasks"): " + lines.map { spoken($0) }.joined(separator: "; ")
    }

    /// A step's box: "review by Codex, done".
    nonisolated static func spoken(step: BNPlanStep, title: String) -> String {
        "\(title.prefix(1).lowercased())\(title.dropFirst()), \(PlanWords.word(step).label.lowercased())"
    }

    /// A lane's head: "lane Small fixes, running, waits for your answer to 9".
    nonisolated static func spoken(lane: BNPlanLane) -> String {
        var parts = ["lane \(lane.title)", PlanWords.word(lane.state).label.lowercased()]
        if !lane.why.isEmpty { parts.append(lane.why) }
        if !lane.waits.isEmpty { parts.append(lane.waits) }
        return parts.joined(separator: ", ")
    }

    // MARK: -

    /// "Just now" → "just now", "18m ago" as it is.
    private static func lower(_ text: String) -> String {
        guard let first = text.first, first.isUppercase else { return text }
        return first.lowercased() + text.dropFirst()
    }

    /// "a", "a and b", "a, b and c".
    nonisolated static func list(_ names: [String]) -> String {
        guard names.count > 1, let last = names.last else { return names.first ?? "" }
        return names.dropLast().joined(separator: ", ") + " and " + last
    }
}
