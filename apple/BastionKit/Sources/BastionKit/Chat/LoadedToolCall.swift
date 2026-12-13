import Foundation

/// A tool in the loaded transcript, in display order. A waiting request is
/// absent from history but still owns its ID. Validate all IDs before filtering.
public struct LoadedToolCall: Identifiable, Sendable {
    public let line: ToolLine
    public let when: UInt64
    public let inputCut: Bool
    public let pending: Bool
    public var id: String { line.id }
    public var failed: Bool { line.status == .failed || line.status == .declined }
    public var status: String { line.status == .running ? "running" : line.status.label }

    public init(line: ToolLine, when: UInt64, inputCut: Bool, pending: Bool = false) {
        self.when = when
        self.pending = pending
        self.inputCut = inputCut || line.inputJSON == #"{"cut":true}"#
        var safeLine = line
        if pending || self.inputCut || ToolCallText.sensitive(line.name)
            || ToolCallText.sensitive(line.command) || ToolCallText.sensitive(line.inputJSON) {
            safeLine.name = ""
        }
        self.line = safeLine
    }

    public var shortName: String? {
        line.name.isEmpty ? nil : String(line.name.unicodeScalars.prefix(Limits.toolTitleMax))
    }

    public var input: String {
        if inputCut { return "Input was cut by the host." }
        if pending { return "Waiting for input…" }
        return line.inputJSON.isEmpty ? "No input recorded." : ToolCallText.safe(line.inputJSON)
    }

    public var output: String {
        if line.status == .running { return "Waiting for the result…" }
        if line.outputCut { return "Output was cut by the host." }
        guard !line.output.isEmpty else { return failed ? "No error details recorded." : "No output recorded." }
        return ToolCallText.safe(line.output)
    }

    public static func history(in state: ChatState, rows: [ChatRow]) -> [Self] {
        let entries = Dictionary(grouping: state.entries, by: \.id)
        var counts: [String: Int] = [:]
        for entry in state.entries {
            if case .item(let item) = entry.body { counts[item.itemID, default: 0] += 1 }
        }
        var calls: [Self] = []
        for row in rows {
            guard case .tools(let tools) = row else { continue }
            for line in tools.lines where line.status != .waiting {
                guard !line.id.isEmpty, !line.id.unicodeScalars.contains(where: {
                    $0.properties.isWhitespace || $0.properties.generalCategory == .control || $0.properties.isBidiControl
                }), counts[line.id] == 1, let matches = entries[line.id], matches.count == 1, let entry = matches.first,
                      case .item(let item) = entry.body, entry.id.utf8.elementsEqual(item.itemID.utf8),
                      item.itemID.utf8.elementsEqual(line.id.utf8), item.kind == .toolCall, !item.redacted,
                      item.status != .unspecified, item.toolKind != .unspecified else { continue }
                if case .UNRECOGNIZED = item.status { continue }
                if case .UNRECOGNIZED = item.toolKind { continue }
                calls.append(Self(line: line, when: entry.tsMs, inputCut: item.inputCut, pending: item.status == .pending))
            }
        }
        return calls
    }
}
