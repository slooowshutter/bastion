import Foundation

// Skeleton S5a. The commands of part 5 (CONTRACTS-5.md section 2), as calls
// of a connection. Each one waits for its result over any reconnect, as
// `Connection.run` does, and throws `CommandError` for an error of the host.
// Until the engine card of a command is merged, the host answers it with an
// error, which the app shows as it shows every error of a command.

/// What `restoreCheckpoint(workspaceID:n:chatID:check:)` gives.
public enum CheckpointRestore: Equatable, Sendable {
    /// The files are restored. The checkpoint holds the state before the
    /// restore, as part 3 says.
    case restored(PWCheckpoint)
    /// The check of the objects did not end in `CHECKPOINT_CHECK_WAIT`:
    /// nothing was restored, and the owner chooses (CONTRACTS-5.md section
    /// 16 rule 5).
    case checkNeeded(PWCheckNeeded)
}

extension Connection {
    /// Makes an entry of the registry of agents, or changes one
    /// (CONTRACTS-5.md 3.1). The answer is the entry as the host keeps it.
    public func upsertAgent(_ agent: PWAgent) async throws -> PWAgent {
        var upsert = PWUpsertAgent()
        upsert.agent = agent
        guard case .agent(let kept) = try await result(of: .upsertAgent(upsert)) else { throw Self.otherKind }
        return kept
    }

    /// Removes an entry that is not built in and that no chat names.
    public func removeAgent(_ agentID: String) async throws {
        var remove = PWRemoveAgent()
        remove.agentID = agentID
        guard case .done = try await result(of: .removeAgent(remove)) else { throw Self.otherKind }
    }

    /// Asks if the program of an agent is there, its version, and if the
    /// account is logged in (CONTRACTS-5.md 3.5). `account` empty: "a".
    public func checkAgent(_ agentID: String, account: String = "") async throws -> PWAgentStatus {
        var check = PWCheckAgent()
        check.agentID = agentID
        check.account = account
        guard case .agentStatus(let status) = try await result(of: .checkAgent(check)) else { throw Self.otherKind }
        return status
    }

    /// Opens the login terminal of an agent and an account (CONTRACTS-5.md
    /// 3.5). The answer is the terminal, as `open_terminal` gives it.
    public func openAgentLogin(_ agentID: String, account: String = "") async throws -> PWTerminalInfo {
        var open = PWOpenAgentLogin()
        open.agentID = agentID
        open.account = account
        guard case .terminal(let terminal) = try await result(of: .openAgentLogin(open)) else { throw Self.otherKind }
        return terminal
    }

    /// The models and the efforts that the agent of a chat offers
    /// (CONTRACTS-5.md section 11).
    public func listModels(_ chatID: String) async throws -> PWModelList {
        var list = PWListModels()
        list.chatID = chatID
        guard case .models(let models) = try await result(of: .listModels(list)) else { throw Self.otherKind }
        return models
    }

    /// The models and the efforts of an agent entry, for a chat that is not
    /// made yet (the new-chat menu, the default of Settings). An ACP entry
    /// lists its models only inside a chat: `FAILED_PRECONDITION`.
    public func listModels(agentID: String) async throws -> PWModelList {
        var list = PWListModels()
        list.agentID = agentID
        guard case .models(let models) = try await result(of: .listModels(list)) else { throw Self.otherKind }
        return models
    }

    /// The project's own config of one agent kind in a workspace, as the
    /// owner must see it before he allows it (CONTRACTS-5.md 5.10 rule 5).
    public func readProjectConfig(workspaceID: String, kind: PWAgentKind) async throws -> PWProjectConfig {
        var read = PWReadProjectConfig()
        read.workspaceID = workspaceID
        read.kind = kind
        guard case .projectConfig(let config) = try await result(of: .readProjectConfig(read)) else { throw Self.otherKind }
        return config
    }

    /// Allows the files that `readProjectConfig` showed, by their `digest`.
    public func allowProjectConfig(workspaceID: String, kind: PWAgentKind, digest: String) async throws {
        var allow = PWAllowProjectConfig()
        allow.workspaceID = workspaceID
        allow.kind = kind
        allow.digest = digest
        guard case .done = try await result(of: .allowProjectConfig(allow)) else { throw Self.otherKind }
    }

    /// Moves a git repository that an agent made inside a workspace to the
    /// trash of the engine. `path`: the `subject` of the notice.
    public func removeNestedRepo(workspaceID: String, path: String) async throws {
        var remove = PWRemoveNestedRepo()
        remove.workspaceID = workspaceID
        remove.path = path
        guard case .done = try await result(of: .removeNestedRepo(remove)) else { throw Self.otherKind }
    }

    /// `restore_checkpoint` with the check of part 5. `check`: `.unspecified`
    /// checks for at most `CHECKPOINT_CHECK_WAIT`, `.full` for as long as it
    /// takes, `.none` not at all (the owner confirmed it).
    public func restoreCheckpoint(workspaceID: String, n: UInt32, chatID: String = "", check: PWCheckpointCheck) async throws -> CheckpointRestore {
        var restore = PWRestoreCheckpoint()
        restore.workspaceID = workspaceID
        restore.n = n
        restore.chatID = chatID
        restore.check = check
        switch try await result(of: .restoreCheckpoint(restore)) {
        case .checkpoint(let saved): return .restored(saved)
        case .checkNeeded(let needed): return .checkNeeded(needed)
        default: throw Self.otherKind
        }
    }
}
