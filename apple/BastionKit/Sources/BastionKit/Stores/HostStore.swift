import Foundation

// Card A5. The state of the `host` stream and its reducer, as pure
// functions. CONTRACTS.md sections 6.3 and 6.4.

/// How a terminal ended.
public enum TerminalExit: Equatable, Sendable {
    case code(Int32)
    case signal(String)
    case unknown
}

public enum TerminalRunState: Equatable, Sendable {
    case starting
    case running
    case exited(TerminalExit)
}

/// One terminal of a host, as the app shows it.
public struct TerminalRecord: Equatable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var folder: String
    public var state: TerminalRunState
    public var epoch: UInt32
    public var cols: Int
    public var rows: Int
    public var createdMs: UInt64
    public var restarts: Int
    /// Part 2: the workspace of the terminal. Empty: it belongs to none.
    public var workspaceID: String
    /// Part 2: a name that the host gave, for example "Setup". Empty: none.
    public var name: String
    /// The last verified foreground-group check, independent of the shell state.
    public var foregroundCommand: Bool?

    public init(
        id: String, title: String, folder: String, state: TerminalRunState, epoch: UInt32, cols: Int, rows: Int, createdMs: UInt64, restarts: Int,
        workspaceID: String = "", name: String = ""
    ) {
        self.id = id
        self.title = title
        self.folder = folder
        self.state = state
        self.epoch = epoch
        self.cols = cols
        self.rows = rows
        self.createdMs = createdMs
        self.restarts = restarts
        self.workspaceID = workspaceID
        self.name = name
    }

    /// Reads the protobuf form. A state that this build does not know, and
    /// `TERMINAL_STATE_UNSPECIFIED`, read as `.starting`. An `EXITED` state
    /// with no `exit` reads as `.exited(.unknown)`.
    public init(_ info: BNTerminalInfo) {
        self.id = info.terminalID
        self.title = info.title
        self.folder = info.folder
        self.state = TerminalRecord.runState(info)
        self.epoch = info.epoch
        self.cols = Int(info.cols)
        self.rows = Int(info.rows)
        self.createdMs = info.createdMs
        self.restarts = Int(info.restarts)
        self.workspaceID = info.workspaceID
        self.name = info.name
        if state == .running, info.hasForegroundCommand {
            foregroundCommand = info.foregroundCommand
        }
    }

    /// A state that this build does not know, and `UNSPECIFIED`, read as
    /// `.starting`.
    private static func runState(_ info: BNTerminalInfo) -> TerminalRunState {
        switch info.state {
        case .running:
            return .running
        case .exited:
            switch info.exit.how {
            case .code(let value):
                return .exited(.code(value))
            case .signal(let name):
                return .exited(.signal(name))
            case .unknown, .none:
                return .exited(.unknown)
            }
        case .starting, .unspecified, .UNRECOGNIZED:
            return .starting
        }
    }
}

/// The state of the `host` stream of one host.
public struct HostState: Equatable, Sendable {
    /// `nil` until the first snapshot.
    public var epoch: UInt32?
    /// The last sequence number that was applied.
    public var seq: UInt64
    /// In the order of `createdMs`, then of `id`.
    public var terminals: [TerminalRecord]
    fileprivate var awaitingTerminalSnapshot = false

    /// A reconnect or gap invalidates samples, but retains the tabs while the host catches up.
    public mutating func clearTerminalActivity() {
        awaitingTerminalSnapshot = true
        for index in terminals.indices where terminals[index].foregroundCommand != nil {
            terminals[index].foregroundCommand = nil
        }
    }
    /// Part 7 (CONTRACTS-7.md 4.5): the pairing offer that lives on the
    /// host, with its asker when one proved the code. `nil`: none lives.
    /// Only a connection of version 2 gets it.
    public var pairOffer: BNPairOfferInfo?
    /// Part 7: the last `pair_offer_ended` of this stream since its last
    /// snapshot. `nil` after a snapshot.
    public var lastPairEnd: BNPairOfferEnded?
    /// Part 17 (CONTRACTS-17.md 3): the latest steps of each long command
    /// of this connection, by `command_id`. Emptied by a snapshot.
    public var commandSteps: [String: BNCommandSteps]

    public init() {
        self.epoch = nil
        self.seq = 0
        self.terminals = []
        self.pairOffer = nil
        self.lastPairEnd = nil
        self.commandSteps = [:]
    }
}

/// What the caller must do after a message.
public enum HostEffect: Equatable, Sendable {
    case none
    /// An event is missing. Subscribe to `host` again.
    case subscribeAgain
}

public enum HostStore {
    /// Applies one message of the `host` stream to `state`.
    ///
    /// - `resume_reset` with a `HostReset`: the whole state is replaced:
    ///   the terminals, and `pairOffer` from the snapshot (`nil` when it has
    ///   none); `lastPairEnd` becomes `nil`.
    /// - `pair_offer_upserted`: `pairOffer` becomes that offer.
    /// - `pair_offer_ended`: `lastPairEnd` becomes that end, and `pairOffer`
    ///   becomes `nil` when it is the offer that ended.
    /// - `host_event`: judged with `SeqCursor`. `applied` changes the list
    ///   and keeps its order. `duplicate` changes nothing. `gap` changes
    ///   nothing and returns `.subscribeAgain`.
    /// - A `host_event` before the first snapshot returns `.subscribeAgain`.
    /// - Any other message changes nothing.
    public static func reduce(_ state: inout HostState, _ message: BNHostMessage) -> HostEffect {
        switch message.body {
        case .resumeReset(let reset):
            // Only a host reset takes the whole state. A terminal reset here
            // belongs to the terminal stream and changes nothing.
            guard case .host(let host) = reset.state else { return .none }
            var terminals = host.snapshot.terminals.map(TerminalRecord.init)
            sort(&terminals)
            state.epoch = reset.epoch
            state.seq = host.seq
            state.terminals = terminals
            state.awaitingTerminalSnapshot = false
            state.pairOffer = host.snapshot.hasPairOffer ? host.snapshot.pairOffer : nil
            state.lastPairEnd = nil
            state.commandSteps = [:]
            return .none

        case .hostEvent(let event):
            // Events mean nothing before the first snapshot.
            guard state.epoch != nil else { return .subscribeAgain }
            var cursor = SeqCursor(seq: state.seq)
            switch cursor.accept(event.seq) {
            case .applied:
                apply(&state, event)
                state.seq = cursor.seq
                return .none
            case .duplicate:
                return .none
            case .gap, .wrongEpoch:
                return .subscribeAgain
            }

        default:
            return .none
        }
    }

    /// The list is always in the order of `createdMs`, then of `id`.
    private static func sort(_ terminals: inout [TerminalRecord]) {
        terminals.sort { left, right in
            left.createdMs == right.createdMs ? left.id < right.id : left.createdMs < right.createdMs
        }
    }

    private static func apply(_ state: inout HostState, _ event: BNHostEvent) {
        switch event.event {
        case .terminalUpserted(let info):
            var record = TerminalRecord(info)
            if state.awaitingTerminalSnapshot { record.foregroundCommand = nil }
            if let index = state.terminals.firstIndex(where: { $0.id == record.id }) {
                state.terminals[index] = record
            } else {
                state.terminals.append(record)
            }
            sort(&state.terminals)
        case .terminalRemoved(let removed):
            // A removal of a terminal that is not there is no error.
            state.terminals.removeAll { $0.id == removed.terminalID }
        // Part 7: the pairing offer (CONTRACTS-7.md 4.5).
        case .pairOfferUpserted(let offer):
            state.pairOffer = offer
        case .pairOfferEnded(let ended):
            state.lastPairEnd = ended
            // An end of an older offer leaves the one that lives now.
            if state.pairOffer?.offerID == ended.offerID { state.pairOffer = nil }
        // Part 17: the live steps of a long command (CONTRACTS-17.md 3).
        case .commandSteps(let steps):
            state.commandSteps[steps.commandID] = steps
        // The events of part 2 and the chats of part 3 belong to `WorkStore`
        // (cards A10 and A17). They change no terminal.
        case .organizationUpserted, .gitLoginUpserted, .projectUpserted, .projectRemoved, .workspaceUpserted, .workspaceRemoved,
             .chatUpserted, .chatRemoved, .workspaceProgressUpserted, .workspaceGroupUpserted, .workspaceGroupRemoved, .none:
            break
        // Part 6: the ports of a workspace (card A33). They change no terminal.
        case .workspacePorts:
            break
        // Part 5: the registry of agents. It changes no terminal.
        case .agentUpserted, .agentRemoved:
            break
        // Part 4 & Part 26: the tools and Phone Bridge entries of a host belong to `ToolsStore`.
        case .mcpServerUpserted, .mcpServerRemoved, .subagentUpserted, .subagentRemoved, .deviceUpserted, .deviceRemoved,
            .phoneUpserted, .phoneRemoved, .toolsChanged:
            break
        // Part 30: Chief's actions, items and plans belong to `WorkStore`
        // (card A3000, `WorkState.chief`). They change no terminal.
        case .chiefActionUpserted, .chiefItemUpserted, .planUpserted:
            break
        }
    }
}

// Card A408. The part 4 lists of the `host` stream go to `ToolsStore`
// (card A401), beside the terminals.
extension HostStore {
    /// `reduce`, and then the same message for `tools`: the snapshot of a
    /// host reset replaces its lists (and counts as `.servers`: every chat
    /// reads its tools again), and an event that `reduce` applied goes to
    /// `ToolsStore.apply(event:)`. A duplicate, a gap and an event before
    /// the first snapshot change no list and give no change.
    @MainActor
    public static func reduce(_ state: inout HostState, _ message: BNHostMessage, tools: ToolsStore) -> (effect: HostEffect, tools: ToolsChange?) {
        let seq = state.seq
        let effect = reduce(&state, message)
        switch message.body {
        case .resumeReset(let reset):
            guard case .host(let host) = reset.state else { return (effect, nil) }
            tools.apply(snapshot: host.snapshot)
            return (effect, .servers)
        case .hostEvent(let event):
            // `reduce` moves the position only for an event that it applied.
            guard state.seq != seq else { return (effect, nil) }
            return (effect, tools.apply(event: event))
        default:
            return (effect, nil)
        }
    }
}
