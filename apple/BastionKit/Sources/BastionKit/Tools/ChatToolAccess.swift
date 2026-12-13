import Foundation

/// A snapshot of the tool profile. It does not say which tools the agent has called.
public struct ChatToolAccess: Sendable, Equatable {
    public struct Row: Identifiable, Sendable, Equatable {
        public let id: Int
        public let name: String
        public let source: String
        public let status: String
        public let available: Bool
    }

    public let summary: String
    public let rows: [Row]
    public let incomplete: Bool

    public static func read(chatID: String, on connection: Connection, generation: Int) async throws -> Self {
        guard validID(chatID), await connection.chatActionGeneration == generation else {
            throw ConnectionError.stopped
        }
        try Task.checkCancellation()
        let reply = try await connection.listChatTools(chatID)
        try Task.checkCancellation()
        guard await connection.chatActionGeneration == generation else { throw ConnectionError.stopped }
        guard let snapshot = Self(reply, chatID: chatID) else {
            throw CommandError(code: .internal, message: "The Mac returned tools for a different chat.")
        }
        return snapshot
    }

    private static func validID(_ value: String) -> Bool {
        !value.isEmpty && !value.unicodeScalars.contains {
            $0.properties.isWhitespace || $0.properties.isBidiControl || $0.properties.generalCategory == .control
        }
    }

    private static func label(_ value: String) -> String? {
        guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !value.contains("/"), !value.contains("\\"),
              !value.unicodeScalars.contains(where: {
                  $0.properties.isBidiControl || $0.properties.generalCategory == .control
              }), !ToolCallText.sensitive(value) else { return nil }
        return String(value.unicodeScalars.prefix(Limits.toolTitleMax))
    }

    private static func builtin(_ tool: BNToolEntry) -> Bool {
        let parts = tool.key.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false)
        return parts.count == 3 && parts[0] == "builtin" && !parts[1].isEmpty
            && AgentKinds.all.contains { $0.builtInID == parts[1] }
            && parts[2].utf8.elementsEqual(tool.name.utf8)
            && tool.name.wholeMatch(of: /[a-zA-Z0-9_-]+/) != nil
    }

    /// The server-level setting is a heading, not another tool.
    init?(_ reply: BNChatTools, chatID: String) {
        guard Self.validID(chatID), reply.chatID.utf8.elementsEqual(chatID.utf8) else { return nil }
        let tools = reply.tools.filter { $0.origin != .outside || $0.key != "server:\($0.server)" }
        var keys: [String: Int] = [:]
        var names: [String: Int] = [:]
        for tool in tools {
            if !tool.key.isEmpty { keys[tool.key, default: 0] += 1 }
            names[tool.name, default: 0] += 1
        }
        var items: [Row] = []
        var unknown = false
        for (index, tool) in tools.enumerated() {
            let name = Self.label(tool.name)
            let server = Self.label(tool.server)
            let source: String?
            let hub = tool.key.hasPrefix("hub:") && tool.key != "hub:" && Self.validID(tool.key)
            switch tool.origin {
            case .builtIn where Self.builtin(tool) && tool.server.isEmpty:
                source = "Built-in"
            case .agentMcp where Self.builtin(tool):
                source = server.map { "Agent MCP · \($0)" }
            case .engine where hub && tool.server.isEmpty:
                source = "Bastion"
            case .outside where hub || tool.key.isEmpty:
                source = server.map { "MCP · \($0)" }
            default:
                source = nil
            }
            let excluded = tool.key.isEmpty && tool.locked && !tool.offered && tool.origin == .outside
            let known = name != nil && source != nil && names[tool.name] == 1
                && (excluded || keys[tool.key] == 1)
                && [BNToolScope.default, .workspace, .organization].contains(tool.scope)
                && [BNToolState.on, .always, .off].contains(tool.state)
            let enabled = known && tool.offered && tool.state != .off
            var status: String
            if !known {
                status = "Access unknown"
                unknown = true
            } else if tool.state == .off {
                status = "Off"
            } else if !tool.offered {
                status = "Unavailable"
            } else if tool.asks {
                status = "Asks before use"
            } else {
                status = "Available"
            }
            if known && tool.nextPrompt { status += " · Changes apply at the next prompt" }
            items.append(Row(id: index, name: name ?? "Hidden tool", source: source ?? "Unverified source",
                             status: status, available: enabled))
        }
        rows = items
        incomplete = reply.cut || !reply.builtinKnown || unknown
        let count = items.count { $0.available }
        var text = items.isEmpty ? "No tools reported." : "\(count) of \(items.count) listed tools available."
        if !reply.builtinKnown { text += " Built-in tools haven’t been reported yet." }
        if reply.cut { text += " The list is incomplete." }
        if unknown { text += " Some entries couldn’t be verified." }
        summary = text
    }
}
