import Foundation

// Card A401. The commands of part 4 that the app sends (CONTRACTS-4.md
// section 2), as calls of a connection. Each one waits for its result over
// any reconnect, as `Connection.run` does. An error of the host is thrown as
// `CommandError`; a result of another kind as `CommandError` with `INTERNAL`.
//
// The app never formats a `PWCommand` into a log or a text: the text form of
// SwiftProtobuf walks every field, and `set_mcp_secret` holds a secret
// (CONTRACTS-4.md section 3). A failure is logged with the name of the
// command only.

extension Connection {
    // MARK: - Outside servers

    /// `upsert_mcp_server`: makes the server, or replaces every field of it
    /// that the client sets. The result is the server as the host keeps it
    /// (state `CONNECTING` or `OFF`).
    public func upsertMcpServer(_ server: PWMcpServer) async throws -> PWMcpServer {
        var upsert = PWUpsertMcpServer()
        upsert.server = server
        guard case .mcpServer(let result) = try await result(of: .upsertMcpServer(upsert)) else { throw Self.otherKind }
        return result
    }

    /// `remove_mcp_server`.
    public func removeMcpServer(_ serverID: String) async throws {
        var remove = PWRemoveMcpServer()
        remove.serverID = serverID
        guard case .done = try await result(of: .removeMcpServer(remove)) else { throw Self.otherKind }
    }

    /// `set_mcp_secret`. `value` goes into this one command and nowhere
    /// else: it is not kept, logged or put into an error. Empty: the secret
    /// is removed. `seenTarget`: where the owner saw the secret going, the
    /// server's `url` for "header" and "oauth", its `command[0]` for an
    /// "env:" slot; the host refuses it when the server changed meanwhile
    /// (`FAILED_PRECONDITION`, CONTRACTS-4.md section 5).
    public func setMcpSecret(serverID: String, slot: String, value: String, seenTarget: String = "") async throws {
        var set = PWSetMcpSecret()
        set.serverID = serverID
        set.slot = slot
        set.value = value
        set.seenTarget = seenTarget
        guard case .done = try await result(of: .setMcpSecret(set)) else { throw Self.otherKind }
    }

    /// `begin_mcp_login` with the port of the app's catcher (8.5 rule 1).
    public func beginMcpLogin(serverID: String, redirectPort: UInt16) async throws -> PWMcpLogin {
        var begin = PWBeginMcpLogin()
        begin.serverID = serverID
        begin.redirectPort = UInt32(redirectPort)
        guard case .mcpLogin(let login) = try await result(of: .beginMcpLogin(begin)) else { throw Self.otherKind }
        return login
    }

    /// `finish_mcp_login` with what the catcher read from the redirect.
    public func finishMcpLogin(serverID: String, flowID: String, code: String, state: String, error: String) async throws -> PWMcpServer {
        var finish = PWFinishMcpLogin()
        finish.serverID = serverID
        finish.flowID = flowID
        finish.code = code
        finish.state = state
        finish.error = error
        guard case .mcpServer(let server) = try await result(of: .finishMcpLogin(finish)) else { throw Self.otherKind }
        return server
    }

    /// `reconnect_mcp_server`.
    public func reconnectMcpServer(_ serverID: String) async throws -> PWMcpServer {
        var reconnect = PWReconnectMcpServer()
        reconnect.serverID = serverID
        guard case .mcpServer(let server) = try await result(of: .reconnectMcpServer(reconnect)) else { throw Self.otherKind }
        return server
    }

    // MARK: - The tool profile

    /// `list_chat_tools`: the rows of the tools panel of a chat (10.4).
    public func listChatTools(_ chatID: String) async throws -> PWChatTools {
        var list = PWListChatTools()
        list.chatID = chatID
        guard case .chatTools(let tools) = try await result(of: .listChatTools(list)) else { throw Self.otherKind }
        return tools
    }

    /// `set_tool_state`. `workspaceID` empty: the entry of the organization.
    /// `.inherit` removes the entry of that scope.
    public func setToolState(organizationID: String, workspaceID: String, key: String, state: PWToolState) async throws {
        var set = PWSetToolState()
        set.organizationID = organizationID
        set.workspaceID = workspaceID
        set.key = key
        set.state = state
        guard case .done = try await result(of: .setToolState(set)) else { throw Self.otherKind }
    }

    // MARK: - Sub-agents

    /// `upsert_subagent`. The result has an empty `prompt`, as the stream.
    public func upsertSubAgent(_ subagent: PWSubAgent) async throws -> PWSubAgent {
        var upsert = PWUpsertSubAgent()
        upsert.subagent = subagent
        guard case .subagent(let result) = try await result(of: .upsertSubagent(upsert)) else { throw Self.otherKind }
        return result
    }

    /// `remove_subagent`.
    public func removeSubAgent(_ subagentID: String) async throws {
        var remove = PWRemoveSubAgent()
        remove.subagentID = subagentID
        guard case .done = try await result(of: .removeSubagent(remove)) else { throw Self.otherKind }
    }

    /// `read_subagent`: the sub-agent with its `prompt` (12.2).
    public func readSubAgent(_ subagentID: String) async throws -> PWSubAgent {
        var read = PWReadSubAgent()
        read.subagentID = subagentID
        guard case .subagent(let subagent) = try await result(of: .readSubagent(read)) else { throw Self.otherKind }
        return subagent
    }

    // MARK: - The device tool (card A406 calls these)

    /// `register_device` on the connection to a host (14.2 rule 2).
    public func registerDevice(name: String) async throws -> PWDeviceTool {
        var register = PWRegisterDevice()
        register.name = name
        guard case .device(let device) = try await result(of: .registerDevice(register)) else { throw Self.otherKind }
        return device
    }

    /// `unregister_device` on the connection to a host.
    public func unregisterDevice() async throws {
        guard case .done = try await result(of: .unregisterDevice(PWUnregisterDevice())) else { throw Self.otherKind }
    }

    /// `answer_device_run`. `result` is set for `RUN_ONCE`, `ALWAYS`,
    /// `ALLOWED_BY_LIST` and `FAILED`, and left out for `nil`.
    public func answerDeviceRun(requestID: String, decision: PWDeviceDecision, result: PWDeviceRunResult?) async throws {
        var answer = PWAnswerDeviceRun()
        answer.requestID = requestID
        answer.decision = decision
        if let result { answer.result = result }
        guard case .done = try await self.result(of: .answerDeviceRun(answer)) else { throw Self.otherKind }
    }

    /// `run_device_command`, on the connection to the app's own Local
    /// engine only (14.5).
    public func runDeviceCommand(_ command: String, cwd: String, timeoutS: UInt32) async throws -> PWDeviceRunResult {
        var run = PWRunDeviceCommand()
        run.command = command
        run.cwd = cwd
        run.timeoutS = timeoutS
        guard case .deviceRunResult(let result) = try await result(of: .runDeviceCommand(run)) else { throw Self.otherKind }
        return result
    }
}
