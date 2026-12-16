import Foundation

/// A tool in the loaded transcript, in display order. A waiting request is
/// absent from history but still owns its ID. Validate all IDs before filtering.
public struct LoadedToolCall: Identifiable, Sendable {
    public struct HelperStep: Equatable, Sendable {
        public let verb: String
        public let status: String
        public let duration: String?
    }

    public private(set) var helperSteps: [HelperStep] = []
    public let line: ToolLine
    public let when: UInt64
    public let inputCut: Bool
    public let pending: Bool
    public private(set) var durationMs: UInt64?
    private(set) var measuredStartMs: UInt64?
    private var runningStartMs: UInt64?
    public var duration: String? { Self.formatted(durationMs) }

    /// The caller supplies a current clock from the host that owns the open chat.
    public func liveDuration(atHostMs now: UInt64?) -> String? {
        guard line.status == .running, !pending, let start = runningStartMs, let now, now >= start,
              now <= UInt64(Date.distantFuture.timeIntervalSince1970 * 1_000) else { return nil }
        return ChatRows.duration(now - start)
    }

    static func formatted(_ durationMs: UInt64?) -> String? {
        guard let durationMs else { return nil }
        return durationMs < 1_000 ? "\(durationMs) ms" : ChatRows.duration(durationMs)
    }
    public var id: String { line.id }

    /// Only the direct steps visible in this transcript, never a lifetime total.
    public var helperSummary: (title: String, text: String)? {
        guard !helperSteps.isEmpty else { return nil }
        let rows = helperSteps.enumerated().map { index, step in
            let detail = [step.verb, step.status, step.duration].compactMap { $0 }.joined(separator: " · ")
            return "\(index + 1). \(detail)"
        }
        return ("Helper steps · \(rows.count) loaded", rows.joined(separator: "\n"))
    }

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

    /// A snapshot leaves the transcript behind. Never keep a command, file
    /// action, raw identifier or unfiltered value in the displayed copy.
    func recorded(at end: UInt64, hideInput: Bool) -> Self {
        let cut = hideInput || inputCut
        let text = cut ? "" : ToolCallText.safe(line.inputJSON)
        let result = line.outputCut ? "" : ToolCallText.safe(line.output)
        let row = ToolLine(id: "recorded-\(end)", verb: line.verb, name: "", isPath: false, status: line.status,
                           command: "", output: result, outputCut: line.outputCut, inputJSON: text)
        var recorded = Self(line: row, when: when, inputCut: cut)
        recorded.durationMs = durationMs
        recorded.measuredStartMs = measuredStartMs
        return recorded
    }

    public var statusWithDuration: String {
        duration.map { "\(status) · \($0)" } ?? status
    }

    public var resultTitle: String {
        let title = failed ? "Error" : "Output"
        return duration.map { "\(title) · \($0)" } ?? title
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

    /// Keep only metadata for the transcript. Reading times must not parse
    /// inputs, build a second list of calls or retain the loaded messages.
    public struct Observations {
        public struct Call {
            fileprivate let id: String
            fileprivate let when: UInt64
            fileprivate let status: BNToolStatus
            fileprivate let inputCut: Bool
            fileprivate let durationMs: UInt64?
            fileprivate let measuredStartMs: UInt64?
            fileprivate let runningStartMs: UInt64?
            public var duration: String? { LoadedToolCall.formatted(durationMs) }
        }

        private var calls: [String: Call] = [:]
        fileprivate var hasLinkedTools = false

        public init(in state: ChatState) {
            var seen = Set<String>()
            for entry in state.entries {
                let unique = seen.insert(entry.id).inserted
                if !unique { calls[entry.id] = nil }
                guard case .item(let item) = entry.body else { continue }
                // A malformed item claims both IDs, even if it is hidden or waiting.
                guard entry.id.utf8.elementsEqual(item.itemID.utf8) else {
                    seen.insert(item.itemID)
                    calls[item.itemID] = nil
                    continue
                }
                guard unique, item.kind == .toolCall, !item.redacted, !entry.id.isEmpty,
                      !entry.id.unicodeScalars.contains(where: {
                          $0.properties.isWhitespace || $0.properties.generalCategory == .control || $0.properties.isBidiControl
                      }), item.status != .unspecified, item.status != .awaitingApproval, item.toolKind != .unspecified
                else { continue }
                if case .UNRECOGNIZED = item.status { continue }
                if case .UNRECOGNIZED = item.toolKind { continue }
                if !item.parentItemID.isEmpty { hasLinkedTools = true }
                calls[entry.id] = Call(id: entry.id, when: entry.tsMs, status: item.status, inputCut: item.inputCut,
                                       durationMs: ChatRows.status(item.status) == .running ? nil : entry.toolDurationMs,
                                       measuredStartMs: entry.toolStartedAtMs,
                                       runningStartMs: item.status == .running ? entry.runningStart(in: state) : nil)
            }
        }

        public subscript(_ line: ToolLine) -> Call? {
            guard let call = calls[line.id], call.id.utf8.elementsEqual(line.id.utf8),
                  ChatRows.status(call.status) == line.status else { return nil }
            return call
        }
    }

    public static func history(in state: ChatState, rows: [ChatRow]) -> [Self] {
        let observed = Observations(in: state)
        var calls: [Self] = []
        var claimed = Set(state.approvals.map(\.itemID))
        var visible: [String: Int] = [:]
        for row in rows {
            if case .approval(let request) = row {
                claimed.insert(request.itemID)
                visible[request.itemID] = nil
            }
            guard case .tools(let tools) = row else { continue }
            for line in tools.lines {
                // Even a stale or malformed line makes a second claim ambiguous.
                let entry = observed[line]
                if observed.hasLinkedTools {
                    let unique = claimed.insert(line.id).inserted
                    visible[line.id] = unique && entry != nil ? calls.endIndex : nil
                }
                guard let entry else { continue }
                var call = Self(line: line, when: entry.when, inputCut: entry.inputCut, pending: entry.status == .pending)
                call.durationMs = entry.durationMs
                call.measuredStartMs = entry.measuredStartMs
                call.runningStartMs = entry.runningStartMs
                calls.append(call)
            }
        }
        if !visible.isEmpty { groupSteps(in: state, visible: visible, calls: &calls) }
        return calls
    }

    private static func groupSteps(in state: ChatState, visible: [String: Int], calls: inout [Self]) {
        // Only roots already encountered in transcript order can own direct children.
        var roots: [String: (index: Int, turn: String)] = [:]
        for entry in state.entries {
            guard let index = visible[entry.id], case .item(let item) = entry.body, !item.synthetic,
                  entry.id.utf8.count <= Limits.eventNameMaxBytes,
                  entry.turnID.utf8.count <= Limits.eventNameMaxBytes, ChatToolAccess.validID(entry.turnID)
            else { continue }
            if item.parentItemID.isEmpty {
                if item.toolKind == .agent { roots[entry.id] = (index, entry.turnID) }
                continue
            }
            guard let root = roots[item.parentItemID], root.index < index,
                  calls[root.index].id.utf8.elementsEqual(item.parentItemID.utf8),
                  root.turn.utf8.elementsEqual(entry.turnID.utf8) else { continue }
            let activity = LoadedToolActivity(calls[index])
            let step = HelperStep(verb: ChatRows.verb(item.toolKind), status: activity.word, duration: activity.duration)
            calls[root.index].helperSteps.append(step)
        }
    }
}
