import Foundation
import Network
import os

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

    /// The URL that `dial` opens, or `nil` when it has none (the local
    /// socket, a fake of a test). A keyed connection needs it: it checks the
    /// tailnet before each dial, and the dialed address must be one that the
    /// host signed (CONTRACTS-7.md 3.2). A dialer that a keyed connection
    /// uses must give it (the fixture dialer of A715 too): with `nil`, every
    /// try of a keyed connection fails with the row `unreachable`.
    var endpoint: URL? { get }
}

extension TransportDialer {
    // To go once the four dialers of the tests of apple/MacApp write their
    // own `nil`: then the compiler asks every dialer for its endpoint.
    public var endpoint: URL? { nil }
}

public enum TransportError: Error, Equatable {
    /// The socket did not open. The text is the cause.
    case notConnected(String)
    /// The host sent something that is not a frame of CONTRACTS.md section 2.
    case badFrame(String)
    /// The host answered the upgrade of a WebSocket with this HTTP status in
    /// place of 101, for example 403 when it refused the peer before any
    /// frame (CONTRACTS.md 11.1, CONTRACTS-7.md 5.3 row 3).
    case httpStatus(Int)
}

// Card A4 (lead). The local socket: frames as records (CONTRACTS.md section 2.3).

/// Dials the local socket of an engine.
public struct LocalSocketDialer: TransportDialer {
    private let path: String

    public init(path: String) {
        self.path = path
    }

    public func dial() async throws -> any Transport {
        let connection = NWConnection(to: .unix(path: path), using: .tcp)
        try await LocalSocketTransport.open(connection)
        return LocalSocketTransport(connection)
    }
}

private actor LocalSocketTransport: Transport {
    private let connection: NWConnection
    private var decoder = RecordDecoder()

    init(_ connection: NWConnection) {
        self.connection = connection
    }

    /// Starts the connection and waits until it is ready, or fails.
    static func open(_ connection: NWConnection) async throws {
        let once = Once()
        try await withCheckedThrowingContinuation { (waiter: CheckedContinuation<Void, any Error>) in
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if once.first() { waiter.resume() }
                case .failed(let error), .waiting(let error):
                    // `waiting` means that nothing listens on the socket: do not wait, the caller tries again later.
                    if once.first() {
                        connection.cancel()
                        waiter.resume(throwing: TransportError.notConnected("\(error)"))
                    }
                case .cancelled:
                    if once.first() { waiter.resume(throwing: TransportError.notConnected("cancelled")) }
                default:
                    break
                }
            }
            connection.start(queue: .global(qos: .userInitiated))
        }
    }

    func send(_ frame: Data) async throws {
        let record = try RecordCodec.encode(frame)
        try await withCheckedThrowingContinuation { (waiter: CheckedContinuation<Void, any Error>) in
            connection.send(
                content: record,
                completion: .contentProcessed { error in
                    if let error { waiter.resume(throwing: error) } else { waiter.resume() }
                })
        }
    }

    func receive() async throws -> Data? {
        while true {
            do {
                if let frame = try decoder.next() { return Data(frame) }
            } catch {
                throw TransportError.badFrame("\(error)")
            }
            let chunk: Data? = try await withCheckedThrowingContinuation { (waiter: CheckedContinuation<Data?, any Error>) in
                connection.receive(minimumIncompleteLength: 1, maximumLength: 256 * 1024) { data, _, isComplete, error in
                    if let data, !data.isEmpty {
                        waiter.resume(returning: data)
                    } else if let error {
                        waiter.resume(throwing: error)
                    } else if isComplete {
                        waiter.resume(returning: nil)
                    } else {
                        waiter.resume(returning: Data())
                    }
                }
            }
            guard let chunk else { return nil }
            decoder.append(chunk)
        }
    }

    func close() {
        connection.cancel()
    }
}

/// Lets exactly one caller through. The state handler of a connection can
/// fire more than one time, and a continuation takes one answer.
private final class Once: Sendable {
    private let done = OSAllocatedUnfairLock(initialState: false)

    func first() -> Bool {
        done.withLock { done in
            if done { return false }
            done = true
            return true
        }
    }
}

// Card A4 (lead). The WebSocket of a host on the tailnet: one frame is one
// binary message.

/// Dials the WebSocket of a host.
public struct WebSocketDialer: TransportDialer {
    private let url: URL

    /// One session for every WebSocket. It uses no proxy of the system:
    /// `hello` holds the token, and a proxy on this Mac would read it. It
    /// also keeps nothing on disk.
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.connectionProxyDictionary = [:]
        return URLSession(configuration: configuration)
    }()

    public init(url: URL) {
        self.url = url
    }

    public var endpoint: URL? { url }

    /// Returns at once, before the socket is open. A send or a receive on
    /// the transport waits for the open, so the handshake time of the
    /// connection covers it.
    ///
    /// A plain `ws://` URL is dialed only for a tailnet or loopback host
    /// (`isPlainAllowed`): `hello` holds the device token, and only
    /// Tailscale (or the loopback) keeps it from being read on the way. The
    /// app bundle allows plain sockets to any host (its Info.plist, for the
    /// tailnet addresses), so this check is the one that holds. Any other
    /// host needs `wss://`.
    public func dial() async throws -> any Transport {
        guard url.scheme?.lowercased() != "ws" || Self.isPlainAllowed(host: url.host ?? "") else {
            throw TransportError.notConnected("a plain ws:// connection is only for a Tailscale or loopback address: use wss:// for \(url.host ?? "this host")")
        }
        let task = Self.session.webSocketTask(with: url)
        task.maximumMessageSize = Limits.maxMessageFrame
        task.resume()
        return WebSocketTransport(task)
    }
}

extension WebSocketDialer {
    /// A host that a plain `ws://` may reach, in canonical form only: an
    /// IPv4 address in 100.64.0.0/10 (Tailscale) or 127.0.0.0/8, written as
    /// four decimal numbers with no leading zero; an IPv6 address in
    /// fd7a:115c:a1e0::/48 (Tailscale) or `::1`, with no zone; a full
    /// MagicDNS name that ends in `.ts.net`; or `localhost`. A short name, a
    /// number alone or a hex form is refused: the system can resolve it to
    /// any address (security review of 12 Nov).
    public static func isPlainAllowed(host: String) -> Bool {
        let name = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if name == "localhost" || name == "::1" { return true }
        if name.contains(":") {
            return name.hasPrefix("fd7a:115c:a1e0:") && !name.contains("%")
                && name.allSatisfy { $0.isHexDigit || $0 == ":" }
        }
        let parts = name.split(separator: ".", omittingEmptySubsequences: false)
        if parts.count == 4, parts.allSatisfy({ $0.allSatisfy(\.isASCII) && $0.allSatisfy(\.isNumber) }) {
            let canonical = parts.allSatisfy { $0 == "0" || ($0.count <= 3 && $0.first != "0") }
            let octets = parts.compactMap { UInt8($0) }
            guard canonical, octets.count == 4 else { return false }
            return octets[0] == 127 || (octets[0] == 100 && (64...127).contains(octets[1]))
        }
        // A MagicDNS name: labels of letters, digits and "-", ending in ts.net.
        let labelsOK = parts.count >= 3 && parts.allSatisfy { label in
            !label.isEmpty && label.allSatisfy { ($0.isASCII && ($0.isLetter || $0.isNumber)) || $0 == "-" }
        }
        return labelsOK && name.hasSuffix(".ts.net")
    }
}

private struct WebSocketTransport: Transport {
    private let task: URLSessionWebSocketTask

    init(_ task: URLSessionWebSocketTask) {
        self.task = task
    }

    func send(_ frame: Data) async throws {
        do {
            try await task.send(.data(frame))
        } catch {
            throw upgradeRefusal() ?? error
        }
    }

    func receive() async throws -> Data? {
        let message: URLSessionWebSocketTask.Message
        do {
            message = try await task.receive()
        } catch {
            throw upgradeRefusal() ?? error
        }
        switch message {
        case .data(let frame): return frame
        case .string: throw TransportError.badFrame("a WebSocket text message")
        @unknown default: throw TransportError.badFrame("an unknown kind of WebSocket message")
        }
    }

    /// The host answered the upgrade with an HTTP status that is not 101:
    /// the error of the system then only says "bad server response", and the
    /// status is the cause that the app shows.
    private func upgradeRefusal() -> TransportError? {
        guard let response = task.response as? HTTPURLResponse, response.statusCode != 101 else { return nil }
        return .httpStatus(response.statusCode)
    }

    func close() async {
        task.cancel(with: .goingAway, reason: nil)
    }
}
