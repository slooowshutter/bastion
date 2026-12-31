import Foundation

/// A display filter. Decisions, author attribution, replies and copy still use the full transcript.
public struct QuietChief: Sendable {
    private let routine: Set<String>

    public init(_ state: ChatState) {
        let finished = Set(state.entries.compactMap { entry -> String? in
            guard case .turn(let turn) = entry.body, turn.status == .completed, !entry.turnID.isEmpty else { return nil }
            return entry.turnID
        })
        routine = Set(state.entries.compactMap { entry -> String? in
            guard finished.contains(entry.turnID), !entry.isStreaming, entry.commandApproval == nil,
                  case .item(let item) = entry.body, !item.synthetic, !item.outputCut else { return nil }
            if item.kind == .reasoning, item.status == .unspecified || item.status == .completed { return entry.id }
            guard item.kind == .toolCall, item.status == .completed else { return nil }
            switch item.toolKind {
            case .read, .search, .fetch: return entry.id
            default: return nil
            }
        })
    }

    /// Keep a mixed or uncertain group whole, including calls whose source is no longer loaded.
    public func hides(_ id: String) -> Bool { routine.contains(id) }

    public func hides(_ row: ChatRow) -> Bool {
        switch row {
        case .reasoning(let thought): return !thought.isStreaming && hides(thought.id)
        case .tools(let tools):
            return !tools.running && tools.failed == 0 && !tools.lines.isEmpty
                && tools.lines.allSatisfy { $0.status == .done && hides($0.id) }
        default: return false
        }
    }
}
