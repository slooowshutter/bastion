import Foundation

/// Cross-reference the checked profile with the loaded part of this chat only.
/// Titles, formatted commands, filenames and server display names are not tool IDs.
public struct AgentToolMap: Sendable {
    public struct Tool: Identifiable, Sendable {
        public var id: Int { access.id }
        public let access: ChatToolAccess.Row
        public let calls: [LoadedToolCall]?
        public var running: Int { calls?.count { $0.line.status == .running } ?? 0 }

        public var activity: String? {
            guard let calls else { return nil }
            guard let recent = calls.first else { return "No loaded calls" }
            if running > 0 { return "Running" }
            if recent.failed { return "Failed" }
            if let duration = recent.duration { return "Last call \(duration)" }
            return recent.line.status == .done ? "Completed" : "Last call \(recent.status)"
        }
    }

    public let rows: [Tool]
    public let total: Int?

    /// History may include tools that left the profile or cannot be attributed safely.
    public var unmatched: Int? {
        guard let total else { return nil }
        return total - rows.reduce(0) { $0 + ($1.calls?.count ?? 0) }
    }

    public let running: Int?

    public init(access: ChatToolAccess, state: ChatState?, agents: [BNAgent] = []) {
        guard let state, state.chat.chatID.utf8.elementsEqual(access.chatID.utf8),
              let family = Self.family(of: state.chat, in: agents) else {
            rows = access.rows.map { Tool(access: $0, calls: nil) }
            total = nil
            running = nil
            return
        }
        let history = LoadedToolCall.history(in: state, rows: ChatRows.make(state, timeZone: .current, locale: .current))
        total = history.count
        running = history.count { $0.line.status == .running }

        // A truncated list may be missing a second entry with the very same name.
        var byName: [String: ChatToolAccess.Row] = [:]
        for row in access.rows where !access.incomplete && row.callFamily?.allows(family) == true {
            byName[row.name] = row
        }
        var matched: [Int: [LoadedToolCall]] = [:]
        if !byName.isEmpty {
            var owner: [String: Int] = [:]
            for entry in state.entries {
                guard case .item(let item) = entry.body, item.parentItemID.isEmpty,
                      let tool = byName[item.name], tool.name.utf8.elementsEqual(item.name.utf8) else { continue }
                owner[entry.id] = tool.id
            }
            // Only unique, non-redacted entries survive LoadedToolCall.history.
            for call in history.reversed() where !call.pending && !call.inputCut && !call.line.name.isEmpty {
                guard let id = owner[call.id] else { continue }
                matched[id, default: []].append(call)
            }
        }
        rows = access.rows.map { row in
            Tool(access: row, calls: byName[row.name]?.id == row.id ? matched[row.id] ?? [] : nil)
        }
    }

    private static func family(of chat: BNChat, in agents: [BNAgent]) -> String? {
        let id = AgentKinds.orClaude(chat.agent)
        let entries = agents.filter { $0.agentID == id }
        let kind: AgentKind?
        if let entry = entries.first {
            guard entries.count == 1, entry.agentID.utf8.elementsEqual(id.utf8) else { return nil }
            kind = AgentKinds.of(entry)
        } else {
            kind = AgentKinds.all.first { $0.builtInID == id }
        }
        guard let kind, kind.kind == .claude || kind.kind == .codex || kind.flavor == "opencode" else { return nil }
        return kind.builtInID
    }
}
