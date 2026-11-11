import Foundation

/// Something that moves whole frames between this client and one host. Two
/// exist: the WebSocket and the local socket. The connection uses any
/// (ARCHITECTURE.md section 16, test 2: one client code path).
public protocol Transport: Sendable {
    /// Sends one frame, whole.
    func send(_ frame: Data) async throws

    /// The next frame. `nil`: the host closed in the normal way.
    func receive() async throws -> Data?

    /// Closes. A `receive` that waits then ends.
    func close() async
}

/// Opens a transport to one host. Each new connection attempt calls it.
public protocol TransportDialer: Sendable {
    func dial() async throws -> any Transport
}

/// Card A4 (lead). Dials the local socket of an engine: frames as records
/// (CONTRACTS.md section 2.3).
public struct LocalSocketDialer: TransportDialer {
    public init(path: String) {
        notBuilt("A4")
    }

    public func dial() async throws -> any Transport {
        notBuilt("A4")
    }
}

/// Card A4 (lead). Dials the WebSocket of a host.
public struct WebSocketDialer: TransportDialer {
    public init(url: URL) {
        notBuilt("A4")
    }

    public func dial() async throws -> any Transport {
        notBuilt("A4")
    }
}
