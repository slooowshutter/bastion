import Foundation
import BastionKit

// Card A1701. Why a prompt of the queue waits, in the place of the bare word
// "Queued": nothing waits in silence (CONTRACTS-17.md 2.3 rule 3, bug 7).

enum QueueReason {
    /// What a prompt that the host has (not `sending`) waits for.
    enum Wait: Equatable, Sendable {
        /// The workspace is not ready: its setup does this step now.
        case workspace(step: String)
        /// A turn of the chat runs, also while it waits for an approval or
        /// for a limit.
        case turn
        /// Nothing of the chat stands in its way: the machine does not
        /// start its turn.
        case machine
        /// The chat's session is not known (not given, or a state of a newer engine).
        case unknown
    }

    /// The first of these that holds: the workspace is not ready
    /// (`workspaceStep`), a turn runs (`isRunning`, or the session is
    /// starting, running, waits for an approval, compacts or waits at a
    /// limit), the session is idle or has no process yet (`exited`: a new
    /// chat, until the machine starts its process); else `unknown`.
    static func wait(workspaceStep: String?, isRunning: Bool, session: BNSessionState?) -> Wait {
        if let workspaceStep { return .workspace(step: workspaceStep) }
        if isRunning { return .turn }
        switch session {
        case .starting?, .running?, .requiresAction?, .compacting?, .limitWait?: return .turn
        case .idle?, .exited?, .unspecified?: return .machine
        default: return .unknown
        }
    }

    /// The words of the row: "Starts when the workspace is ready · <step>",
    /// "Sends when this turn ends", and for `machine` once it waited
    /// `Limits.slowHintAfter`: "Waiting for <machine> · <n> s", `n` in whole
    /// seconds. Else "Queued": a turn starts at once, as a rule.
    static func text(_ wait: Wait, machine: String, waited: TimeInterval) -> String {
        switch wait {
        case .workspace(let step): "Starts when the workspace is ready · \(step)"
        case .turn: "Sends when this turn ends"
        case .machine where waited >= Limits.slowHintAfter: "Waiting for \(machine.isEmpty ? "its machine" : machine) · \(Int(waited)) s"
        case .machine, .unknown: "Queued"
        }
    }
}
