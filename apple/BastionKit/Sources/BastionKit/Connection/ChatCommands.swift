import Foundation

// Card A17. The commands of a chat (CONTRACTS-3.md section 11.1), as calls
// of a connection. Checked Dashboard actions are bound to one connection.

/// The host answered a command with an error, or with a result of another
/// kind than the command has.
public struct CommandError: Error, Equatable, Sendable {
    public var code: BNErrorCode
    /// For people and logs. Code never reads it.
    public var message: String

    public init(code: BNErrorCode, message: String) {
        self.code = code
        self.message = message
    }
}

extension Connection {
    /// `account` empty: the first account of the organization. `model` and
    /// `effort` empty: the default of the agent. `agent` (part 5): the ID of
    /// an agent entry; empty: "claude" (CONTRACTS-5.md 3.3).
    public func createChat(workspaceID: String, account: String = "", model: String = "", effort: String = "", agent: String = "") async throws -> BNChat {
        var create = BNCreateChat()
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
    /// session of the agent (CONTRACTS-5.md 5.5). `continueAtReset` (to-do
    /// 23): the switch of the limit line, for this chat (CONTRACTS-6.md 9.4).
    public func updateChat(
        _ chatID: String, title: String? = nil, model: String? = nil, effort: String? = nil, account: String? = nil, newSession: Bool? = nil,
        continueAtReset: Bool? = nil
    ) async throws -> BNChat {
        var update = BNUpdateChat()
        update.chatID = chatID
        if let title { update.title = title }
        if let model { update.model = model }
        if let effort { update.effort = effort }
        if let account { update.account = account }
        if let newSession { update.newSession = newSession }
        if let continueAtReset { update.continueAtReset = continueAtReset }
        guard case .chat(let chat) = try await result(of: .updateChat(update)) else { throw Self.otherKind }
        return chat
    }

    /// `promptID` is made here, by the client. The same ID sent again
    /// changes nothing and answers with the state of that prompt
    /// (CONTRACTS-3.md 7.3 rule 1).
    /// Card A318. `steer`: give it to the turn that runs, when the host can;
    /// else it waits in the queue as with false (CONTRACTS-3.md 18.4 rule 1).
    public func sendPrompt(
        _ blocks: [BNPromptBlock], to chatID: String, promptID: String = BastionID.make(), steer: Bool = false
    ) async throws -> BNPromptStatus {
        var send = BNSendPrompt()
        send.chatID = chatID
        send.promptID = promptID
        send.blocks = blocks
        send.steer = steer
        guard case .prompt(let status) = try await result(of: .sendPrompt(send)) else { throw Self.otherKind }
        return status
    }

    /// Card A318. Gives an accepted prompt of the queue to the turn that
    /// runs (CONTRACTS-3.md 18.4 rule 2). `DELIVERED`: it was given;
    /// `ACCEPTED`: it is on its way (Codex) and still in the queue.
    public func steerPrompt(_ promptID: String, in chatID: String) async throws -> BNPromptStatus {
        var steer = BNSteerPrompt()
        steer.chatID = chatID
        steer.promptID = promptID
        guard case .prompt(let status) = try await result(of: .steerPrompt(steer)) else { throw Self.otherKind }
        return status
    }

    /// One part of a file that the owner attached (CONTRACTS-3.md 15.1).
    /// `AttachmentUpload.send` calls it for each part.
    public func uploadAttachment(_ part: BNUploadAttachment) async throws -> BNUploadStatus {
        guard case .upload(let status) = try await result(of: .uploadAttachment(part)) else { throw Self.otherKind }
        return status
    }

    /// Takes an accepted prompt out of the queue.
    public func cancelPrompt(_ promptID: String, in chatID: String) async throws {
        var cancel = BNCancelPrompt()
        cancel.chatID = chatID
        cancel.promptID = promptID
        try await done(.cancelPrompt(cancel))
    }

    /// Ends the turn that runs. `cancelQueued`: also empties the queue.
    public func interruptChat(_ chatID: String, cancelQueued: Bool = false) async throws {
        var interrupt = BNInterruptChat()
        interrupt.chatID = chatID
        interrupt.cancelQueued = cancelQueued
        try await done(.interruptChat(interrupt))
    }

    /// `decision` is `allowOnce` or `deny`. `message`, for a deny: what the
    /// agent is told. An answer for a request that does not wait any more
    /// changes nothing and is no error (CONTRACTS-3.md section 8 rule 4).
    /// `choiceID` (part 5): the `id` of one of the `choices` of the request;
    /// `decision` is then the kind of that choice (CONTRACTS-5.md 9.3).
    public func answerApproval(_ requestID: String, in chatID: String, decision: BNApprovalOption, message: String = "", choiceID: String = "") async throws {
        var answer = BNAnswerApproval()
        answer.chatID = chatID
        answer.requestID = requestID
        answer.decision = decision
        answer.message = message
        answer.choiceID = choiceID
        try await done(.answerApproval(answer))
    }

    /// Stops the agent process of the chat. The queue stays.
    public func stopChat(_ chatID: String) async throws {
        var stop = BNStopChat()
        stop.chatID = chatID
        try await done(.stopChat(stop))
    }

    /// Starts the head of the queue when no turn runs.
    public func retryChat(_ chatID: String) async throws {
        var retry = BNRetryChat()
        retry.chatID = chatID
        try await done(.retryChat(retry))
    }

    /// The host checks the displayed chat and turn under its lock. An older host must never get an unchecked retry.
    public func checkedChatAction(_ request: BNCheckedChatAction, generation: Int) async throws {
        guard chatActionGeneration == generation else { throw ConnectionError.stopped }
        try await done(.checkedChatAction(request))
    }

    /// The stored events that end just before `beforeSeq`, oldest first: one
    /// page for `ChatStore.prepend`. `firstSeq` 1: nothing is older.
    public func readEvents(_ chatID: String, beforeSeq: UInt64) async throws -> BNEventList {
        var read = BNReadEvents()
        read.chatID = chatID
        read.beforeSeq = beforeSeq
        guard case .events(let list) = try await result(of: .readEvents(read)) else { throw Self.otherKind }
        return list
    }

    /// The checkpoints of a workspace, newest first.
    public func listCheckpoints(workspaceID: String) async throws -> [BNCheckpoint] {
        var list = BNListCheckpoints()
        list.workspaceID = workspaceID
        guard case .checkpoints(let found) = try await result(of: .listCheckpoints(list)) else { throw Self.otherKind }
        return found.checkpoints
    }

    /// Puts the files of a workspace back to checkpoint `n`. The answer is
    /// the checkpoint that holds the state before the restore. `chatID`: the
    /// chat that gets the line "restored". Empty: none.
    public func restoreCheckpoint(workspaceID: String, n: UInt32, chatID: String = "") async throws -> BNCheckpoint {
        var restore = BNRestoreCheckpoint()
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
    func result(of command: BNCommand.OneOf_Body) async throws -> BNCommandResult.OneOf_Result {
        switch try await run(command).result {
        case .error(let error)?: throw CommandError(code: error.code, message: error.message)
        case let result?: return result
        case nil: throw Self.otherKind
        }
    }

    private func done(_ command: BNCommand.OneOf_Body) async throws {
        guard case .done = try await result(of: command) else { throw Self.otherKind }
    }
}
