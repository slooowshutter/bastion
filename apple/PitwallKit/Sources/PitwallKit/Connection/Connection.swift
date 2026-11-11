import Foundation

// Card A4 (lead). One connection to one host, on any transport: the
// handshake, the pings, the positions, resume and the "catching up" mark.
// CONTRACTS.md sections 4, 6.3 and 12.

/// What `hello` needs.
public struct Credentials: Equatable, Sendable {
    public var deviceID: String
    public var token: String
    public var build: String

    public init(deviceID: String, token: String, build: String) {
        self.deviceID = deviceID
        self.token = token
        self.build = build
    }
}

/// The states of CONTRACTS.md section 4.4.
public enum ConnectionState: Equatable, Sendable {
    case disconnected
    case connecting
    case handshaking
    case ready
    /// The host refused. No retry until the owner acts.
    case rejected(PWRejectCode)
}

/// What a connection tells the app.
public enum ConnectionEvent: Sendable {
    case state(ConnectionState)
    /// `welcome` arrived.
    case welcome(PWWelcome)
    /// The `host` stream: a reset or an event, for `HostStore.reduce`.
    case host(PWHostMessage)
    /// A terminal view must start again with this size (`resume_reset`).
    case terminalReset(terminalID: String, cols: Int, rows: Int)
    /// Bytes for a terminal view, in order: snapshot bytes, then output.
    case terminalOutput(terminalID: String, bytes: Data)
    /// A terminal stream is behind (`true`) or current (`false`).
    case terminalCatchingUp(terminalID: String, Bool)
    /// A notice for the person, for example dropped keys.
    case notice(terminalID: String?, text: String)
}

/// One connection to one host. It connects again by itself.
public actor Connection {
    public init(dialer: any TransportDialer, credentials: Credentials) {
        notBuilt("A4")
    }

    /// Everything that happens, in order. One reader.
    public nonisolated var events: AsyncStream<ConnectionEvent> {
        notBuilt("A4")
    }

    /// Starts to connect, and keeps the connection up until `stop`.
    public func start() {
        notBuilt("A4")
    }

    public func stop() async {
        notBuilt("A4")
    }

    /// The wake probe of CONTRACTS.md section 4.3.
    public func probe() async {
        notBuilt("A4")
    }

    /// Sends a command and waits for its result. It keeps the command ID
    /// over a reconnect.
    public func run(_ command: PWCommand.OneOf_Body) async throws -> PWCommandResult {
        notBuilt("A4")
    }

    /// Follows the output of a terminal, and resumes it after each reconnect.
    public func watchTerminal(_ terminalID: String) {
        notBuilt("A4")
    }

    public func unwatchTerminal(_ terminalID: String) {
        notBuilt("A4")
    }

    /// Input for a terminal, under the rules of CONTRACTS.md section 12.
    public func sendInput(_ bytes: Data, to terminalID: String) {
        notBuilt("A4")
    }
}
