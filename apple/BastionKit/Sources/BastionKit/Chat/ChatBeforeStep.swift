/// A completed tool in the current request's turn. A ToolLine's name
/// can itself be a command or a query. Keep only the tool's identity,
/// outcome and size of its output in a dashboard preview.
public struct ChatBeforeStep: Equatable, Sendable {
    public let verb: String
    public let name: String
    public let status: ToolLineStatus
    public let outputLines: Int
    public let outputCut: Bool

    public var preview: String {
        if outputCut { return "Output cut" }
        if outputLines == 0 { return "" }
        return outputLines == 1 ? "1 line of output" : "\(outputLines) lines of output"
    }

    /// The caller holds this chat's state and the rows made from that state.
    /// A replay can list an approval before its tool's turn has arrived.
    public static func beforeApproval(_ row: ApprovalRow, in state: ChatState, rows: [ChatRow]) -> [Self] {
        guard state.sessionState == .requiresAction || state.sessionState == .running,
              !row.itemID.isEmpty, !row.requestID.isEmpty,
              state.approvals.filter({ $0.itemID == row.itemID || $0.id == row.requestID }).count == 1,
              state.approvals.contains(where: { $0.itemID == row.itemID && $0.id == row.requestID }),
              let at = state.entries.lastIndex(where: { $0.id == row.itemID }),
              case .item(let item) = state.entries[at].body, item.kind == .toolCall, item.itemID == row.itemID,
              item.status == .awaitingApproval || item.status == .running || item.status == .pending,
              let boundary = rows.firstIndex(of: .approval(row)) else { return [] }
        return preceding(at, in: state, rows: rows[..<boundary])
    }

    public static func beforeFailure(in state: ChatState, rows: [ChatRow]) -> [Self] {
        guard state.sessionState == .idle || state.sessionState == .exited,
              state.approvals.isEmpty, state.queue.isEmpty, state.startSteps == nil,
              let at = state.entries.lastIndex(where: { if case .turn = $0.body { true } else { false } }),
              case .turn(let turn) = state.entries[at].body, turn.status == .failed,
              let boundary = rows.lastIndex(where: { if case .turnEnd = $0 { true } else { false } }),
              case .turnEnd(let end) = rows[boundary], end.isError, end.id == state.entries[at].id else { return [] }
        return preceding(at, in: state, rows: rows[..<boundary])
    }

    private static func preceding(_ at: Int, in state: ChatState, rows: ArraySlice<ChatRow>) -> [Self] {
        let anchor = state.entries[at]
        guard !anchor.turnID.isEmpty, !anchor.isStreaming,
              state.entries.count(where: { $0.id == anchor.id }) == 1 else { return [] }
        for entry in state.entries[(at + 1)...] {
            if !entry.turnID.isEmpty, entry.turnID != anchor.turnID { return [] }
            switch entry.body {
            case .turn, .start: return []
            case .item(let item) where item.kind == .userMessage || state.approvals.isEmpty: return []
            case .checkpoint(let point) where point.restored: return []
            default: break
            }
        }

        // Entries bind a tool to a turn. Chat rows bind it to a visible
        // transcript position, including groups around a pending request.
        var items: [String: BNItem] = [:]
        for entry in state.entries[..<at].reversed() {
            if !entry.turnID.isEmpty, entry.turnID != anchor.turnID { break }
            if case .turn = entry.body { break }
            guard case .item(let item) = entry.body else { continue }
            if item.kind == .userMessage { break }
            guard entry.turnID == anchor.turnID, !entry.isStreaming, item.kind == .toolCall,
                  !item.itemID.isEmpty, item.itemID == entry.id else { continue }
            guard items.updateValue(item, forKey: entry.id) == nil else { return [] }
        }
        var result: [Self] = []
        for row in rows.reversed() {
            if case .turnEnd = row { break }
            if case .user = row { break }
            if case .restored = row { break }
            guard case .tools(let tools) = row else { continue }
            for line in tools.lines.reversed() {
                guard let item = items.removeValue(forKey: line.id),
                      (line.status == .done && item.status == .completed) || (line.status == .failed && item.status == .failed),
                      line.outputCut == item.outputCut, line.output == item.output else { continue }
                result.append(Self(item: item, line: line))
                if result.count == 3 { return result.reversed() }
            }
        }
        return result.reversed()
    }

    private init(item: BNItem, line: ToolLine) {
        // Only fixed verbs and names may cross this boundary. In particular
        // MCP tools, titles and the first line of a command are arbitrary.
        switch line.verb {
        case "Read", "Edited", "Searched", "Ran", "Fetched", "Asked an agent", "Asked", "Planned":
            verb = line.verb
        default: verb = "Used"
        }
        name = switch item.toolKind {
        case .read: "Read"
        case .edit: item.name == "Write" ? "Write" : "Edit"
        case .search: item.name == "Grep" ? "Grep" : item.name == "Glob" ? "Glob" : "Search"
        case .execute: item.name == "Bash" ? "Bash" : "Terminal"
        case .fetch: "Fetch"
        case .agent: "Sub-agent"
        case .question: "Question"
        case .planExit: "Plan"
        case .mcp: "MCP tool"
        default: "Tool"
        }
        status = line.status
        outputCut = line.outputCut
        // As in the chat's Show all count, a final newline adds no row.
        let tail = line.output.last.map { $0.isNewline ? 0 : 1 } ?? 0
        outputLines = line.outputCut ? 0 : line.output.count(where: \.isNewline) + tail
    }
}
