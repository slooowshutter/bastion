import Foundation

// Card A3000 (CONTRACTS-30.md 10.1 point 2, 10.5 and docs/TODO.md 93.5). The
// words of a plan, the same in both apps: the label and the tone of each
// state of a plan, a lane, a task and a step, the owner's yes, the title of
// a step, and what became of an item that is not a task. Pure functions.
// Each app has one color for each tone.

/// How a state of a plan is colored.
public enum PlanTone: String, Equatable, Sendable, CaseIterable {
    /// It did not start, or it will not run: waiting, off, dropped, stopped.
    case quiet
    /// An agent works on it.
    case working
    /// It waits for the owner.
    case needsYou
    /// Its PR is open and waits for the merge.
    case inReview
    /// Done, or merged.
    case done
    case failed
}

/// A label and its tone.
public struct PlanWord: Equatable, Sendable {
    public var label: String
    public var tone: PlanTone

    public init(_ label: String, _ tone: PlanTone) {
        self.label = label
        self.tone = tone
    }
}

public enum PlanWords {
    // MARK: The states

    /// A plan: "Proposed", "Running", "Done", "Stopped". `UNSPECIFIED` and a
    /// state that this build does not know read as "Proposed": nothing runs.
    public static func word(_ state: BNPlanState) -> PlanWord {
        switch state {
        case .running: PlanWord("Running", .working)
        case .done: PlanWord("Done", .done)
        case .stopped: PlanWord("Stopped", .quiet)
        case .proposed, .unspecified, .UNRECOGNIZED: PlanWord("Proposed", .quiet)
        }
    }

    /// A lane. `UNSPECIFIED` and a state that this build does not know read
    /// as "Waiting", the state that the check gives every lane (8.3 rule 7).
    public static func word(_ state: BNPlanLaneState) -> PlanWord {
        switch state {
        case .starting: PlanWord("Starting", .working)
        case .running: PlanWord("Running", .working)
        case .review: PlanWord("Reviewing", .working)
        case .needsYou: PlanWord("Needs you", .needsYou)
        case .inReview: PlanWord("In review", .inReview)
        case .merged: PlanWord("Merged", .done)
        case .failed: PlanWord("Failed", .failed)
        case .stopped: PlanWord("Stopped", .quiet)
        case .dropped: PlanWord("Dropped", .quiet)
        case .waiting, .unspecified, .UNRECOGNIZED: PlanWord("Waiting", .quiet)
        }
    }

    /// A task. `UNSPECIFIED` and an unknown state read as "Waiting".
    public static func word(_ state: BNPlanTaskState) -> PlanWord {
        switch state {
        case .running: PlanWord("Running", .working)
        case .done: PlanWord("Done", .done)
        case .failed: PlanWord("Failed", .failed)
        case .dropped: PlanWord("Dropped", .quiet)
        case .waiting, .unspecified, .UNRECOGNIZED: PlanWord("Waiting", .quiet)
        }
    }

    /// A step of the kind `kind`. A test that runs waits for the owner:
    /// "Needs you". `UNSPECIFIED` and an unknown state read as "Waiting".
    public static func word(_ state: BNPlanStepState, of kind: BNPlanStepKind) -> PlanWord {
        switch state {
        case .running: kind == .ownerTest ? PlanWord("Needs you", .needsYou) : PlanWord("Reviewing", .working)
        case .done: PlanWord("Done", .done)
        case .failed: PlanWord("Failed", .failed)
        case .off: PlanWord("Off", .quiet)
        case .waiting, .unspecified, .UNRECOGNIZED: PlanWord("Waiting", .quiet)
        }
    }

    /// The word of a step, from its own kind and state.
    public static func word(_ step: BNPlanStep) -> PlanWord {
        word(step.state, of: step.kind)
    }

    // MARK: The owner's yes (8.1 and 10.5 rule 4)

    /// The button of the first yes, on a PROPOSED plan.
    public static let start = "Start"
    /// The button of the yes to a change, on a RUNNING plan that waits for
    /// one.
    public static let yesGoOn = "Yes, go on"
    /// The line above the graph of a RUNNING plan that waits for the yes.
    public static let changedLine = "Chief changed the plan"

    /// True for a RUNNING plan that Chief changed after the owner's yes: its
    /// `started_ms` is older than its `changed_ms` (8.1). Its lanes that
    /// started go on, and no WAITING lane starts until the owner says
    /// "Yes, go on". A change by hand keeps the yes: the engine moves
    /// `started_ms` with `changed_ms`.
    public static func waitsForYes(_ plan: BNPlan) -> Bool {
        plan.state == .running && plan.startedMs < plan.changedMs
    }

    /// True for a lane that waits for that yes: a WAITING lane of a plan
    /// that waits for one. The page marks it (10.5 rule 4); its `waits`
    /// says "waits for your yes to the change".
    public static func waitsForYes(_ lane: BNPlanLane, of plan: BNPlan) -> Bool {
        waitsForYes(plan) && (lane.state == .waiting || lane.state == .unspecified)
    }

    /// The button that says yes to `plan`: `start` for a PROPOSED plan,
    /// `yesGoOn` for a RUNNING one that waits for a yes. Both send
    /// `start_plan`. `nil`: the plan needs no yes.
    public static func yes(_ plan: BNPlan) -> String? {
        if plan.state == .proposed { return start }
        return waitsForYes(plan) ? yesGoOn : nil
    }

    // MARK: The boxes

    /// The title of a step's box (10.5 rule 2): "You test", or "Review by
    /// <agent>" with the name of the agent that the caller looked up
    /// (`AgentKinds.name(ofAgent:in:)` of `step.agent`). With no name, the
    /// engine picks the reviewer (8.6): "Review by another agent".
    public static func title(of step: BNPlanStep, agentName: String = "") -> String {
        switch step.kind {
        case .ownerTest: "You test"
        default: agentName.isEmpty ? "Review by another agent" : "Review by \(agentName)"
        }
    }

    /// The numbers of the items that a task comes from, as its box shows
    /// them: "4", or "4, 5".
    public static func number(of task: BNPlanTask) -> String {
        task.items.map(String.init).joined(separator: ", ")
    }

    /// Under a task that waits for the owner's answer: "waits for your
    /// answer to 9". Empty when it waits for none, or the item is answered.
    public static func waits(_ task: BNPlanTask, items: [BNPlanItem]) -> String {
        guard task.waitsForItem != 0, let item = items.first(where: { $0.number == task.waitsForItem }), item.answer.isEmpty else { return "" }
        return "waits for your answer to \(task.waitsForItem)"
    }

    /// On the iPhone, in place of an arrow between two lanes (11.2 rule 2):
    /// "after <title>".
    public static func after(_ title: String) -> String {
        "after \(title)"
    }

    // MARK: What is not a task

    /// Where an item that is not a task went (10.5 rule 3): "7 → Ideas",
    /// "8 → answered: <Chief's answer>", "9 → asked: <the question>",
    /// "3 → not placed: <why>". The part after the colon is left out with
    /// the colon when the note is empty. `nil` for a task.
    public static func notTask(_ item: BNPlanItem) -> String? {
        let went: String
        switch item.kind {
        case .task: return nil
        case .idea: return "\(item.number) → Ideas"
        case .questionToChief: went = "answered"
        case .questionForOwner: went = "asked"
        case .notPlaced, .unspecified, .UNRECOGNIZED: went = "not placed"
        }
        let note = item.note.trimmingCharacters(in: .whitespacesAndNewlines)
        return note.isEmpty ? "\(item.number) → \(went)" : "\(item.number) → \(went): \(note)"
    }

    /// The titles of the tasks of a TEST item, one for each line of its body
    /// (8.5 rule 5). The engine starts each line with "- ", which a view
    /// draws as its own mark: the dash is left out.
    public static func testTasks(_ body: String) -> [String] {
        body.split(separator: "\n", omittingEmptySubsequences: true).map { line in
            String(line.hasPrefix("- ") ? line.dropFirst(2) : line)
        }
    }
}
