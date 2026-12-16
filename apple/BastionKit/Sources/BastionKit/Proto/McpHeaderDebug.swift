import SwiftProtobuf

// SwiftProtobuf walks nested fields directly when printing a packet, bypassing
// the debugDescription of its children. Only format unrelated packets that way.
private func protobufDebug<T: SwiftProtobuf.Message>(_ message: T) -> String {
    let name = String(reflecting: T.self)
    #if DEBUG
    return name + ":\n" + message.textFormatString()
    #else
    return name
    #endif
}

// Rename uses the public row before the host has checked its new label.
extension BNMcpHeaderKey {
    public var debugDescription: String { "McpHeaderKey(<redacted>)" }
}

extension BNMcpHeaderValue {
    public var debugDescription: String { "McpHeaderValue(<redacted>)" }
}

extension BNMcpHeaderTarget {
    public var debugDescription: String { "McpHeaderTarget(<redacted>)" }
}

extension BNMcpHeaderKeys.OneOf_Action: CustomDebugStringConvertible {
    public var debugDescription: String { "McpHeaderKeys.Action(<redacted>)" }
}

extension BNMcpHeaderKeys {
    public var debugDescription: String { "McpHeaderKeys(<redacted>)" }
}

extension BNMcpHeaderList {
    public var debugDescription: String { "McpHeaderList(<redacted>)" }
}

extension BNSetProjectPrompt: CustomReflectable {
    public var debugDescription: String { "SetProjectPrompt(<redacted>)" }
    public var customMirror: Mirror { Mirror(self, children: ["text": "<redacted>"], displayStyle: .struct) }
}

extension BNProjectPrompt: CustomReflectable {
    public var debugDescription: String { "ProjectPrompt(<redacted>)" }
    public var customMirror: Mirror { Mirror(self, children: ["text": "<redacted>"], displayStyle: .struct) }
}

extension BNAnswerCurrentTest: CustomReflectable {
    public var debugDescription: String { "AnswerCurrentTest(<redacted>)" }
    public var customMirror: Mirror { Mirror(self, children: ["test": "<redacted>"], displayStyle: .struct) }
}

extension BNCheckAgentServerCopy: CustomReflectable {
    public var debugDescription: String { "CheckAgentServerCopy(<redacted>)" }
    public var customMirror: Mirror { Mirror(self, children: ["target": "<redacted>"], displayStyle: .struct) }
}

extension BNAgentServerCopy: CustomReflectable {
    public var debugDescription: String { "AgentServerCopy(<redacted>)" }
    public var customMirror: Mirror { Mirror(self, children: ["copy": "<redacted>"], displayStyle: .struct) }
}

extension BNAnswerCurrentChiefItem: CustomReflectable {
    public var debugDescription: String { "AnswerCurrentChiefItem(<redacted>)" }
    public var customMirror: Mirror { Mirror(self, children: ["answer": "<redacted>"], displayStyle: .struct) }
}

extension BNChiefItem: CustomReflectable {
    public var debugDescription: String { "ChiefItem(<redacted>)" }
    public var customMirror: Mirror { Mirror(self, children: ["item": "<redacted>"], displayStyle: .struct) }
}

extension BNCommand {
    fileprivate var containsSecret: Bool {
        switch body {
        case .mcpHeaderKeys?, .setMcpSecret?, .runWorkspaceCommand?, .checkWorkspaceCommand?, .setProjectPrompt?: true
        case .reopenCurrentTest?, .answerCurrentChiefItem?, .checkAgentServerCopy?: true
        case .setVaultKey?, .setVoiceKey?, .setVoiceProvider?, .changeVaultPool?: true
        default: false
        }
    }

    public var debugDescription: String {
        containsSecret ? "Command(<redacted>)" : protobufDebug(self)
    }
}

extension BNClientMessage {
    public var debugDescription: String {
        if case .command(let command)? = body, command.containsSecret {
            return "ClientMessage(<redacted>)"
        }
        return protobufDebug(self)
    }
}

extension BNCommandResult {
    fileprivate var containsSecret: Bool {
        switch result {
        case .mcpHeaderList?, .projectPrompt?, .chiefItem?, .agentServerCopy?: true
        default: false
        }
    }

    public var debugDescription: String {
        containsSecret ? "CommandResult(<redacted>)" : protobufDebug(self)
    }
}

extension BNHostMessage {
    public var debugDescription: String {
        if case .commandResult(let reply)? = body, reply.containsSecret {
            return "HostMessage(<redacted>)"
        }
        return protobufDebug(self)
    }
}
