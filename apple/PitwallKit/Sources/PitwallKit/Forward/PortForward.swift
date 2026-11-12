import Foundation
import Network

// Card A33a. The forward of a port of a workspace to `localhost` of this
// Mac: the app listens on `127.0.0.1`, and carries each TCP connection
// over one WebSocket of its own to the host engine. CONTRACTS-6.md 11.2
// (decision 11: the app forwards, it holds the host records and the tokens).

/// Which port of which workspace, on which host, with which device.
public struct ForwardTarget: Equatable, Sendable {
    /// The WebSocket address of the host, as its record has it:
    /// "ws://<name>:<port>/v1/socket" (`HostRecord.Endpoint.webSocket`).
    public var socketURL: URL
    /// The device ID of this app at that host, and its token.
    public var deviceID: String
    public var token: String
    public var workspaceID: String
    /// The port on the host.
    public var port: UInt16

    public init(socketURL: URL, deviceID: String, token: String, workspaceID: String, port: UInt16) {
        self.socketURL = socketURL
        self.deviceID = deviceID
        self.token = token
        self.workspaceID = workspaceID
        self.port = port
    }
}

/// One open forward.
public struct ForwardInfo: Equatable, Sendable {
    public var workspaceID: String
    /// The port on the host.
    public var port: UInt16
    /// The port on `127.0.0.1` of this Mac: the same number, or the next
    /// free one above it.
    public var localPort: UInt16

    public init(workspaceID: String, port: UInt16, localPort: UInt16) {
        self.workspaceID = workspaceID
        self.port = port
        self.localPort = localPort
    }
}

public enum ForwardError: Error, Equatable, Sendable {
    /// `Limits.forwardsMax` forwards are open already.
    case tooManyForwards
    /// No port from the wanted one up to 65535 is free on `127.0.0.1`.
    case noFreePort
    /// The address of the host is no "ws://" or "wss://" URL with a host.
    case badHost
}

/// The forwards of the app. One for the whole app (card A35 owns it and
/// calls `closeAll()` when the app quits).
///
/// **Open.** `open` listens with an `NWListener` on `127.0.0.1` only
/// (`requiredLocalEndpoint` with the host "127.0.0.1": never on another
/// address of this Mac), TCP, on the port of the target; when that port
/// is taken, on the next one above it that is free, up to 65535.
///
/// **A connection.** For each TCP connection that the listener accepts:
/// 1. When the forward already has `Limits.forwardConnectionsMax`
///    connections, the new one is closed at once.
/// 2. Else the forwarder opens one WebSocket to `url(for:)` with a
///    `URLSessionWebSocketTask` of a session of its own (an ephemeral
///    configuration with an empty `connectionProxyDictionary`, as
///    `WebSocketDialer`: no proxy of this Mac may see the token). The
///    request has the header `Authorization` with `authorization(deviceID:
///    token:)`, and no `Origin` header. The token is never in the URL.
///    (`URLSessionWebSocketTask` sends that header: checked on 12 Nov 2026
///    against a plain TCP listener.)
/// 3. Bytes go both ways, one chunk at a time:
///    - From TCP to the host: the forwarder reads at most
///      `Limits.forwardChunkBytes` from the TCP connection, sends them as
///      one binary message, waits for that send to finish, and only then
///      reads again.
///    - From the host to TCP: it receives one message, writes its bytes
///      to the TCP connection, waits for that write to finish, and only
///      then receives again. A text message is an error: both sides close.
/// 4. When one side ends (the TCP connection reached its end or failed;
///    the WebSocket closed or failed, also when the host refused the
///    upgrade with 403 or 404), every byte that was already read from it
///    is delivered to the other side first, then both are closed: the
///    WebSocket with the close code 1000, the TCP connection with
///    `cancel()`. There is no half-close.
/// 5. While the WebSocket is open, the forwarder sends a ping every
///    `Limits.pingInterval` (`sendPing`), and closes both sides when no
///    pong came for `Limits.pingTimeout`.
///
/// Nothing of this is on the main actor, and no call blocks a thread.
/// An error is written to the log (`os.Logger`, subsystem "pitwall",
/// category "forward") with its cause, never with the token.
public actor PortForwarder {
    public init() {}

    /// The address of the WebSocket of a forward: the scheme, the host
    /// and the port of `socketURL`, and the path
    /// "<Limits.forwardPath>/<workspaceID>/<port>"
    /// ("ws://home-mac:41000/v1/fwd/<uuid>/3000"). No query, no user.
    /// `nil` when `socketURL` has another scheme than "ws" or "wss", or no
    /// host.
    public static func url(for target: ForwardTarget) -> URL? {
        notBuilt("A33a")
    }

    /// The value of the header `Authorization`: "Bearer <deviceID>:<token>".
    public static func authorization(deviceID: String, token: String) -> String {
        notBuilt("A33a")
    }

    /// Opens the forward of a target and answers when it listens. A
    /// forward of the same workspace and port that is open already is the
    /// answer, with nothing new opened. Throws `ForwardError.badHost`
    /// (when `url(for:)` is `nil`), `.tooManyForwards` and `.noFreePort`.
    public func open(_ target: ForwardTarget) async throws -> ForwardInfo {
        notBuilt("A33a")
    }

    /// Every open forward, sorted by the workspace ID and then by the port.
    public var forwards: [ForwardInfo] {
        notBuilt("A33a")
    }

    /// How many connections a forward carries now. 0 for one that is not open.
    public func connectionCount(workspaceID: String, port: UInt16) -> Int {
        notBuilt("A33a")
    }

    /// Closes one forward: its listener, and every connection of it (both
    /// sides, as rule 4). It answers when the listener is gone. A forward
    /// that is not open: nothing.
    public func close(workspaceID: String, port: UInt16) async {
        notBuilt("A33a")
    }

    /// Closes every forward. The owner calls it when the app quits, and
    /// with `socketURL` set when the connection to that host is lost for
    /// good: then only the forwards to that host close.
    public func closeAll(socketURL: URL? = nil) async {
        notBuilt("A33a")
    }
}
