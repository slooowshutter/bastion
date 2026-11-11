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

    public init(id: String, title: String, folder: String, state: TerminalRunState, epoch: UInt32, cols: Int, rows: Int, createdMs: UInt64, restarts: Int) {
        self.id = id
        self.title = title
        self.folder = folder
        self.state = state
        self.epoch = epoch
        self.cols = cols
        self.rows = rows
        self.createdMs = createdMs
        self.restarts = restarts
    }

    /// Reads the protobuf form. A state that this build does not know, and
    /// `TERMINAL_STATE_UNSPECIFIED`, read as `.starting`. An `EXITED` state
    /// with no `exit` reads as `.exited(.unknown)`.
    public init(_ info: PWTerminalInfo) {
        notBuilt("A5")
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

    public init() {
        self.epoch = nil
        self.seq = 0
        self.terminals = []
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
    /// - `resume_reset` with a `HostReset`: the whole state is replaced.
    /// - `host_event`: judged with `SeqCursor`. `applied` changes the list
    ///   and keeps its order. `duplicate` changes nothing. `gap` changes
    ///   nothing and returns `.subscribeAgain`.
    /// - A `host_event` before the first snapshot returns `.subscribeAgain`.
    /// - Any other message changes nothing.
    public static func reduce(_ state: inout HostState, _ message: PWHostMessage) -> HostEffect {
        notBuilt("A5")
    }
}
