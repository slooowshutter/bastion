import Foundation

// Card A17. The commands of a chat (CONTRACTS-3.md section 11.1), as calls
// of a connection. Each one waits for its result over any reconnect, as
// `Connection.run` does.

/// The host answered a command with an error, or with a result of another
/// kind than the command has.
public struct CommandError: Error, Equatable, Sendable {
    public var code: PWErrorCode
    /// For people and logs. Code never reads it.
    public var message: String

    public init(code: PWErrorCode, message: String) {
        self.code = code
        self.message = message
    }
}

extension Connection {
    /// `account` empty: the first account of the organization. `model` and
    /// `effort` empty: the default of the agent. `agent` (part 5): the ID of
    /// an agent entry; empty: "claude" (CONTRACTS-5.md 3.3).
    public func createChat(workspaceID: String, account: String = "", model: String = "", effort: String = "", agent: String = "") async throws -> PWChat {
        var create = PWCreateChat()
        create.workspaceID = workspaceID
        create.account = account
        create.model = model
        create.effort = effort
        create.agent = agent
        guard case .chat(let chat) = try await result(of: .createChat(create)) else { throw Self.otherKind }
        return chat
    }

    /// Only a value that is not `nil` changes.
    /// `account` (part 6): the name of an account of the organization, or
    /// "a" (CONTRACTS-6.md 9.1). `newSession` (part 5): true forgets the
    /// session of the agent (CONTRACTS-5.md 5.5).
    public func updateChat(
        _ chatID: String, title: String? = nil, model: String? = nil, effort: String? = nil, account: String? = nil, newSession: Bool? = nil
    ) async throws -> PWChat {
        var update = PWUpdateChat()
        update.chatID = chatID
        if let title { update.title = title }
        if let model { update.model = model }
        if let effort { update.effort = effort }
        if let account { update.account = account }
        if let newSession { update.newSession = newSession }
        guard case .chat(let chat) = try await result(of: .updateChat(update)) else { throw Self.otherKind }
        return chat
    }

    /// Part 14: the chat goes on with the agent `agent` from its next turn;
    /// `model` and `effort`, when given, are those of the new agent
    /// (CONTRACTS-14.md 2.1). While a turn runs the answer has `nextAgent`.
    public func updateChat(_ chatID: String, agent: String, model: String? = nil, effort: String? = nil) async throws -> PWChat {
        var update = PWUpdateChat()
        update.chatID = chatID
        update.agent = agent
        if let model { update.model = model }
        if let effort { update.effort = effort }
        guard case .chat(let chat) = try await result(of: .updateChat(update)) else { throw Self.otherKind }
        return chat
    }

    /// `promptID` is made here, by the client. The same ID sent again
    /// changes nothing and answers with the state of that prompt
    /// (CONTRACTS-3.md 7.3 rule 1).
    public func sendPrompt(_ blocks: [PWPromptBlock], to chatID: String, promptID: String = PitwallID.make()) async throws -> PWPromptStatus {
        var send = PWSendPrompt()
        send.chatID = chatID
        send.promptID = promptID
        send.blocks = blocks
        guard case .prompt(let status) = try await result(of: .sendPrompt(send)) else { throw Self.otherKind }
        return status
    }

    /// One part of a file that the owner attached (CONTRACTS-3.md 15.1).
    /// `AttachmentUpload.send` calls it for each part.
    public func uploadAttachment(_ part: PWUploadAttachment) async throws -> PWUploadStatus {
        guard case .upload(let status) = try await result(of: .uploadAttachment(part)) else { throw Self.otherKind }
        return status
    }

    /// Takes an accepted prompt out of the queue.
    public func cancelPrompt(_ promptID: String, in chatID: String) async throws {
        var cancel = PWCancelPrompt()
        cancel.chatID = chatID
        cancel.promptID = promptID
        try await done(.cancelPrompt(cancel))
    }

    /// Ends the turn that runs. `cancelQueued`: also empties the queue.
    public func interruptChat(_ chatID: String, cancelQueued: Bool = false) async throws {
        var interrupt = PWInterruptChat()
        interrupt.chatID = chatID
        interrupt.cancelQueued = cancelQueued
        try await done(.interruptChat(interrupt))
    }

    /// `decision` is `allowOnce` or `deny`. `message`, for a deny: what the
    /// agent is told. An answer for a request that does not wait any more
    /// changes nothing and is no error (CONTRACTS-3.md section 8 rule 4).
    /// `choiceID` (part 5): the `id` of one of the `choices` of the request;
    /// `decision` is then the kind of that choice (CONTRACTS-5.md 9.3).
    public func answerApproval(_ requestID: String, in chatID: String, decision: PWApprovalOption, message: String = "", choiceID: String = "") async throws {
        var answer = PWAnswerApproval()
        answer.chatID = chatID
        answer.requestID = requestID
        answer.decision = decision
        answer.message = message
        answer.choiceID = choiceID
        try await done(.answerApproval(answer))
    }

    /// Stops the agent process of the chat. The queue stays.
    public func stopChat(_ chatID: String) async throws {
        var stop = PWStopChat()
        stop.chatID = chatID
        try await done(.stopChat(stop))
    }

    /// Starts the head of the queue when no turn runs.
    public func retryChat(_ chatID: String) async throws {
        var retry = PWRetryChat()
        retry.chatID = chatID
        try await done(.retryChat(retry))
    }

    /// The stored events that end just before `beforeSeq`, oldest first: one
    /// page for `ChatStore.prepend`. `firstSeq` 1: nothing is older.
    public func readEvents(_ chatID: String, beforeSeq: UInt64) async throws -> PWEventList {
        var read = PWReadEvents()
        read.chatID = chatID
        read.beforeSeq = beforeSeq
        guard case .events(let list) = try await result(of: .readEvents(read)) else { throw Self.otherKind }
        return list
    }

    /// The checkpoints of a workspace, newest first.
    public func listCheckpoints(workspaceID: String) async throws -> [PWCheckpoint] {
        var list = PWListCheckpoints()
        list.workspaceID = workspaceID
        guard case .checkpoints(let found) = try await result(of: .listCheckpoints(list)) else { throw Self.otherKind }
        return found.checkpoints
    }

    /// Puts the files of a workspace back to checkpoint `n`. The answer is
    /// the checkpoint that holds the state before the restore. `chatID`: the
    /// chat that gets the line "restored". Empty: none.
    public func restoreCheckpoint(workspaceID: String, n: UInt32, chatID: String = "") async throws -> PWCheckpoint {
        var restore = PWRestoreCheckpoint()
        restore.workspaceID = workspaceID
        restore.n = n
        restore.chatID = chatID
        guard case .checkpoint(let saved) = try await result(of: .restoreCheckpoint(restore)) else { throw Self.otherKind }
        return saved
    }

    static var otherKind: CommandError {
        CommandError(code: .internal, message: "the host answered with a result of another kind")
    }

    /// Runs a command. An error of the host is thrown as `CommandError`.
    func result(of command: PWCommand.OneOf_Body) async throws -> PWCommandResult.OneOf_Result {
        switch try await run(command).result {
        case .error(let error)?: throw CommandError(code: error.code, message: error.message)
        case let result?: return result
        case nil: throw Self.otherKind
        }
    }

    private func done(_ command: PWCommand.OneOf_Body) async throws {
        guard case .done = try await result(of: command) else { throw Self.otherKind }
    }
}
