import BastionKit
import Foundation
import UniformTypeIdentifiers

/// A display-only fold. Keep the original rows for Markdown, decisions, file links and output controls.
enum ChatActivity {
    static func rows(_ rows: [ChatRow], expanded: Set<String>, opensTools: Bool,
                     decisions: ChatApprovalOutcome.Groups, artifacts: ChatArtifactReference.Groups) -> [ChatRow] {
        var visible: [ChatRow] = []
        let ids = Set(rows.map(\.id))
        var start = 0

        func finish(at end: Int) {
            let stretch = rows[start..<end]
            guard let last = stretch.lastIndex(where: { if case .tools = $0 { true } else { false } }) else {
                visible.append(contentsOf: stretch)
                return
            }
            // Everything after the last tool, including the final reply, stays on screen.
            let work = stretch[...last]
            var lines: [ToolLine] = []
            var messages = 0
            var summaries = 0
            for row in work {
                switch row {
                case .tools(let tools): lines.append(contentsOf: tools.lines)
                case .text(let text) where text.id.hasSuffix("#0"): messages += 1
                case .reasoning(let thought) where !thought.redacted && !thought.text.isEmpty: summaries += 1
                case .reasoning: messages += 1
                default: break
                }
            }
            guard let first = lines.first, lines.count > 1 || messages > 0 || summaries > 0 else {
                visible.append(contentsOf: stretch)
                return
            }
            // A host-supplied ID must never collide with an extra table row.
            let key = first.id + "#activity"
            guard !ids.contains(key) else {
                visible.append(contentsOf: stretch)
                return
            }
            let agents = lines.count { $0.activityKind == .agent }
            var parts = ["\(lines.count) \(lines.count == 1 ? "tool" : "tools")"]
            if summaries > 0 { parts.append("\(summaries) \(summaries == 1 ? "summary" : "summaries")") }
            if messages > 0 { parts.append("\(messages) \(messages == 1 ? "message" : "messages")") }
            if agents > 0 { parts.append("\(agents) \(agents == 1 ? "subagent" : "subagents")") }
            let header = ToolsRow(id: key, gapAbove: rows[start].gapAbove, lines: lines,
                                  title: parts.joined(separator: ", "),
                                  failed: lines.count { $0.status == .failed || $0.status == .declined },
                                  running: lines.contains { $0.status == .running })
            visible.append(.tools(header))
            if expanded.contains(key) != opensTools {
                for (offset, row) in work.enumerated() {
                    visible.append(offset == 0 ? row.withGap(.listItem) : row)
                }
            }
            visible.append(contentsOf: stretch[(last + 1)...])
        }

        for (index, row) in rows.enumerated() {
            switch row {
            case .tools(let tools) where decisions[tools.id] == nil && !tools.lines.contains(where: { $0.status == .waiting }):
                continue
            case .text(let text) where !text.isStreaming && artifacts[text.id] == nil:
                continue
            case .reasoning(let thought) where !thought.isStreaming:
                continue
            case .turnEnd:
                // The agent can report its result before running a last check.
                if let reply = rows[start..<index].lastIndex(where: { row in
                    if case .text = row { return row.id.hasSuffix("#0") }
                    return false
                }) {
                    finish(at: reply)
                    start = reply
                    while start < index, case .text = rows[start] {
                        visible.append(rows[start])
                        start += 1
                    }
                }
                fallthrough
            default:
                finish(at: index)
                visible.append(row)
                start = index + 1
            }
        }
        finish(at: rows.count)
        return visible
    }

    static func isHeader(_ tools: ToolsRow) -> Bool {
        guard let first = tools.lines.first else { return false }
        return tools.id == first.id + "#activity"
    }
}

extension ToolLine {
    var activityKind: AgentsToolKind {
        if let hubCall { return .server(hubCall.server) }
        return AgentsToolKind(verb: verb, name: name)
    }

    var activitySymbol: String {
        if activityKind == .read, name == "view_image" || Self.isImagePath(name) {
            return "photo"
        }
        return activityKind.symbol
    }

    static func isImagePath(_ path: String) -> Bool {
        UTType(filenameExtension: (path as NSString).pathExtension)?.conforms(to: .image) == true
    }

    var activityLabel: String {
        switch activityKind {
        case .agent: "Agent"
        case .read where activitySymbol == "photo": "Read image"
        case .other: "Tool"
        default: activityKind.name
        }
    }
}
