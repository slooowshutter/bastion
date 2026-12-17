import Foundation
import Network
import os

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
/// An error is written to the log (`os.Logger`, subsystem "bastion",
/// category "forward") with its cause, never with the token.
public actor PortForwarder {
    private struct Key: Hashable {
        var workspaceID: String
        var port: UInt16
    }

    private struct Connection {
        let peer: NWConnection
        let socket: URLSessionWebSocketTask
        let runner: Task<Void, Never>
    }

    private struct Forward {
        let target: ForwardTarget
        let info: ForwardInfo
        let listener: NWListener
        var connections: [UUID: Connection] = [:]
    }

    /// An `open` on its way, from before its first wait to its answer. It
    /// counts under `Limits.forwardsMax` as an open forward does.
    private struct Opening {
        let key: Key
        let target: ForwardTarget
        let task: Task<ForwardInfo, any Error>
        /// `close` came for this forward while it opened: its listener
        /// closes as soon as it is there.
        var closed = false
    }

    private var openForwards: [Key: Forward] = [:]
    private var openings: [UUID: Opening] = [:]

    /// One session for every forward WebSocket, with no proxy of this Mac
    /// and nothing on disk: the header holds the token (as `WebSocketDialer`).
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.connectionProxyDictionary = [:]
        return URLSession(configuration: configuration)
    }()

    private static let logger = Logger(subsystem: "bastion", category: "forward")

    public init() {}

    /// The address of the WebSocket of a forward: the scheme, the host
    /// and the port of `socketURL`, and the path
    /// "<Limits.forwardPath>/<workspaceID>/<port>"
    /// ("ws://home-mac:41000/v1/fwd/<uuid>/3000"). No query, no user.
    /// `nil` when `socketURL` has another scheme than "ws" or "wss", or no
    /// host.
    public static func url(for target: ForwardTarget) -> URL? {
        guard let scheme = target.socketURL.scheme?.lowercased(), scheme == "ws" || scheme == "wss" else { return nil }
        guard let host = target.socketURL.host, !host.isEmpty else { return nil }
        // Only the unreserved characters stay: a workspace ID with a "/", a
        // "?" or a space cannot change the path of the WebSocket.
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        guard let workspace = target.workspaceID.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        var components = URLComponents()
        components.scheme = scheme
        components.host = host
        components.port = target.socketURL.port
        components.percentEncodedPath = "\(Limits.forwardPath)/\(workspace)/\(target.port)"
        return components.url
    }

    /// The value of the header `Authorization`: "Bearer <deviceID>:<token>".
    public static func authorization(deviceID: String, token: String) -> String {
        "Bearer \(deviceID):\(token)"
    }

    /// Opens the forward of a target and answers when it listens. A
    /// forward of the same workspace and port that is open already, or on
    /// its way, is the answer, with nothing new opened. Throws
    /// `ForwardError.badHost` (when `url(for:)` is `nil`), `.tooManyForwards`
    /// and `.noFreePort`, and `CancellationError` when `close` came for the
    /// forward before it listened.
    public func open(_ target: ForwardTarget) async throws -> ForwardInfo {
        let key = Key(workspaceID: target.workspaceID, port: target.port)
        if let open = openForwards[key] { return open.info }
        if let same = openings.values.first(where: { $0.key == key && !$0.closed }) { return try await same.task.value }
        // The forwards on their way count too, and the place is taken with
        // no wait after this check: opens at the same time cannot pass the
        // limit together.
        guard openForwards.count + openings.count < Limits.forwardsMax else { throw ForwardError.tooManyForwards }
        guard Self.url(for: target) != nil else { throw ForwardError.badHost }
        let id = UUID()
        let task = Task { try await self.startListening(target, key: key, id: id) }
        openings[id] = Opening(key: key, target: target, task: task)
        return try await task.value
    }

    /// A preview must never reuse a different pairing's listener, even
    /// when a workspace moved and kept both its ID and its port.
    public func openVerified(_ target: ForwardTarget) async throws -> ForwardInfo? {
        let key = Key(workspaceID: target.workspaceID, port: target.port)
        func matches(_ other: ForwardTarget) -> Bool {
            target == other && target.socketURL.absoluteString.utf8.elementsEqual(other.socketURL.absoluteString.utf8)
                && target.deviceID.utf8.elementsEqual(other.deviceID.utf8)
                && target.token.utf8.elementsEqual(other.token.utf8)
                && target.workspaceID.utf8.elementsEqual(other.workspaceID.utf8)
        }
        if let prior = openForwards[key], !matches(prior.target) { return nil }
        if openings.values.contains(where: { $0.key == key && !$0.closed && !matches($0.target) }) { return nil }
        let info = try await open(target)
        guard let current = openForwards[key], current.info == info, matches(current.target) else { return nil }
        return info
    }

    /// The work of one `open`: a listener on the wanted port, or on the
    /// next free one. The forward is kept only when no `close` came for it
    /// in the meantime; else its listener closes, and this throws
    /// `CancellationError`.
    private func startListening(_ target: ForwardTarget, key: Key, id: UUID) async throws -> ForwardInfo {
        // The place under the limit is free again at the answer, whatever it is.
        defer { openings[id] = nil }
        // A taken port does not throw at the `NWListener`: it fails in its
        // state handler. Try the wanted port, then the next one, up to 65535.
        var candidate = target.port
        while true {
            let listener: NWListener
            do {
                listener = try await Self.listen(port: candidate) { [weak self] peer in
                    Task { await self?.accept(peer, key: key) }
                }
            } catch {
                guard openings[id]?.closed == false else { throw CancellationError() }
                guard candidate < UInt16.max else { throw ForwardError.noFreePort }
                candidate += 1
                continue
            }
            guard openings[id]?.closed == false else {
                listener.cancel()
                throw CancellationError()
            }
            let info = ForwardInfo(workspaceID: target.workspaceID, port: target.port, localPort: candidate)
            openForwards[key] = Forward(target: target, info: info, listener: listener)
            return info
        }
    }

    /// Every open forward, sorted by the workspace ID and then by the port.
    public var forwards: [ForwardInfo] {
        openForwards.values.map(\.info).sorted { ($0.workspaceID, $0.port) < ($1.workspaceID, $1.port) }
    }

    /// How many connections a forward carries now. 0 for one that is not open.
    public func connectionCount(workspaceID: String, port: UInt16) -> Int {
        openForwards[Key(workspaceID: workspaceID, port: port)]?.connections.count ?? 0
    }

    /// Closes one forward: its listener, and every connection of it (both
    /// sides, as rule 4). It answers when the listener is gone. A forward
    /// that is not open: nothing. A forward on its way does not open: its
    /// `open` throws `CancellationError`, and this answers after it.
    public func close(workspaceID: String, port: UInt16) async {
        let key = Key(workspaceID: workspaceID, port: port)
        var onTheirWay: [Task<ForwardInfo, any Error>] = []
        for (id, opening) in openings where opening.key == key {
            openings[id]?.closed = true
            onTheirWay.append(opening.task)
        }
        if let forward = openForwards.removeValue(forKey: key) {
            forward.listener.cancel()
            for connection in forward.connections.values { close(connection) }
        }
        // Its listener is gone once its `open` answered.
        for task in onTheirWay { _ = try? await task.value }
    }

    /// Closes every forward, those on their way too. The owner calls it
    /// when the app quits, and with `socketURL` set when the connection to
    /// that host is lost for good: then only the forwards to that host close.
    public func closeAll(socketURL: URL? = nil) async {
        let open = openForwards.filter { socketURL == nil || $0.value.target.socketURL == socketURL }.map(\.key)
        let onTheirWay = openings.values.filter { socketURL == nil || $0.target.socketURL == socketURL }.map(\.key)
        for key in Set(open + onTheirWay) {
            await close(workspaceID: key.workspaceID, port: key.port)
        }
    }

    // MARK: - The listener

    /// Starts a listener on `127.0.0.1:<port>` and answers when it is ready.
    /// A port that is taken fails in the state handler (`.failed` or
    /// `.waiting`), and the caller tries the next one.
    /// How long a new listener may take to say ready or failed.
    private static let listenWait: TimeInterval = 5

    private static func listen(port: UInt16, handler: @escaping @Sendable (NWConnection) -> Void) async throws -> NWListener {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else { throw ForwardError.noFreePort }
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: nwPort)
        let listener = try NWListener(using: parameters)
        listener.newConnectionHandler = handler
        return try await withCheckedThrowingContinuation { waiter in
            let once = Once()
            // The handler holds the listener strongly until the first answer:
            // with a weak reference nothing kept the listener alive while the
            // caller waited, and a listener freed before `.ready` left this
            // wait open for ever (the BastionKit tests hung in the gate of
            // 13 Nov). The handler is cleared at the answer, which ends the
            // cycle.
            @Sendable func answer(_ result: Result<NWListener, any Error>) {
                guard once.first() else { return }
                listener.stateUpdateHandler = nil
                if case .failure = result { listener.cancel() }
                waiter.resume(with: result)
            }
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready: answer(.success(listener))
                case .failed(let error), .waiting(let error): answer(.failure(error))
                case .cancelled: answer(.failure(ForwardError.noFreePort))
                default: break
                }
            }
            // A listener that says nothing is a port that is not free.
            DispatchQueue.global().asyncAfter(deadline: .now() + Self.listenWait) {
                answer(.failure(ForwardError.noFreePort))
            }
            listener.start(queue: .global(qos: .userInitiated))
        }
    }

    // MARK: - A connection

    /// One accepted TCP connection: open its WebSocket, pump both ways, and
    /// close both when either side ends.
    private func accept(_ peer: NWConnection, key: Key) {
        guard var forward = openForwards[key] else { peer.cancel(); return }
        guard forward.connections.count < Limits.forwardConnectionsMax else { peer.cancel(); return }
        guard let url = Self.url(for: forward.target) else { peer.cancel(); return }

        var request = URLRequest(url: url)
        request.setValue(Self.authorization(deviceID: forward.target.deviceID, token: forward.target.token), forHTTPHeaderField: "Authorization")
        let socket = Self.session.webSocketTask(with: request)
        socket.maximumMessageSize = Limits.forwardChunkBytes
        socket.resume()
        peer.start(queue: .global(qos: .userInitiated))

        let id = UUID()
        let runner = Task { await self.run(peer: peer, socket: socket, key: key, id: id) }
        forward.connections[id] = Connection(peer: peer, socket: socket, runner: runner)
        openForwards[key] = forward
    }

    /// Pumps one connection until a side ends, then closes both. Nonisolated:
    /// the pump runs while the actor stays free for other forwards.
    private nonisolated func run(peer: NWConnection, socket: URLSessionWebSocketTask, key: Key, id: UUID) async {
        let (events, emit) = AsyncStream<Void>.makeStream()
        let once = Once()
        let finished: @Sendable () -> Void = {
            if once.first() { emit.yield() }
        }
        let up = Task { await Self.pumpTCPToSocket(peer: peer, socket: socket, finished: finished) }
        let down = Task { await Self.pumpSocketToTCP(socket: socket, peer: peer, finished: finished) }
        let ping = Task { await Self.pingLoop(socket: socket, finished: finished) }
        for await _ in events { break }
        up.cancel()
        down.cancel()
        ping.cancel()
        // Rule 4: no half-close. The WebSocket closes with 1000, the TCP with cancel.
        socket.cancel(with: .normalClosure, reason: nil)
        peer.cancel()
        await removeConnection(key: key, id: id)
    }

    private func removeConnection(key: Key, id: UUID) {
        openForwards[key]?.connections[id] = nil
    }

    private func close(_ connection: Connection) {
        connection.runner.cancel()
        connection.socket.cancel(with: .normalClosure, reason: nil)
        connection.peer.cancel()
    }

    // MARK: - The pumps

    /// TCP to the host: read at most one chunk, send it whole, wait, read again.
    private static func pumpTCPToSocket(peer: NWConnection, socket: URLSessionWebSocketTask, finished: @escaping @Sendable () -> Void) async {
        defer { finished() }
        while !Task.isCancelled {
            let chunk: Data?
            do {
                chunk = try await read(peer, maximum: Limits.forwardChunkBytes)
            } catch {
                logger.debug("a forward read of the TCP connection failed: \(String(describing: error), privacy: .public)")
                return
            }
            guard let chunk else { return }
            if chunk.isEmpty { continue }
            do {
                try await socket.send(.data(chunk))
            } catch {
                logger.debug("a forward send to the host failed: \(String(describing: error), privacy: .public)")
                return
            }
        }
    }

    /// The host to TCP: receive one message, write it whole, wait, receive again.
    private static func pumpSocketToTCP(socket: URLSessionWebSocketTask, peer: NWConnection, finished: @escaping @Sendable () -> Void) async {
        defer { finished() }
        while !Task.isCancelled {
            let message: URLSessionWebSocketTask.Message
            do {
                message = try await socket.receive()
            } catch {
                logger.debug("a forward receive from the host failed: \(String(describing: error), privacy: .public)")
                return
            }
            let data: Data
            switch message {
            case .data(let bytes): data = bytes
            case .string:
                logger.error("a forward received a text message from the host: both sides close")
                return
            @unknown default:
                logger.error("a forward received an unknown message from the host: both sides close")
                return
            }
            if data.isEmpty { continue }
            do {
                try await write(peer, data)
            } catch {
                logger.debug("a forward write to the TCP connection failed: \(String(describing: error), privacy: .public)")
                return
            }
        }
    }

    /// Rule 5: one ping every `pingInterval`, and both sides close when no
    /// pong came for `pingTimeout`.
    private static func pingLoop(socket: URLSessionWebSocketTask, finished: @escaping @Sendable () -> Void) async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(Limits.pingInterval))
            if Task.isCancelled { return }
            if !(await ping(socket)) {
                logger.debug("a forward got no pong: both sides close")
                finished()
                return
            }
        }
    }

    /// One ping. `true`: a pong came within `pingTimeout`.
    private static func ping(_ socket: URLSessionWebSocketTask) async -> Bool {
        await withCheckedContinuation { (waiter: CheckedContinuation<Bool, Never>) in
            let once = Once()
            socket.sendPing { error in
                if once.first() { waiter.resume(returning: error == nil) }
            }
            Task {
                try? await Task.sleep(for: .seconds(Limits.pingTimeout))
                if once.first() { waiter.resume(returning: false) }
            }
        }
    }

    private static func read(_ connection: NWConnection, maximum: Int) async throws -> Data? {
        try await withCheckedThrowingContinuation { waiter in
            connection.receive(minimumIncompleteLength: 1, maximumLength: maximum) { data, _, isComplete, error in
                if let error {
                    waiter.resume(throwing: error)
                } else if let data, !data.isEmpty {
                    waiter.resume(returning: data)
                } else if isComplete {
                    waiter.resume(returning: nil)
                } else {
                    waiter.resume(returning: Data())
                }
            }
        }
    }

    private static func write(_ connection: NWConnection, _ data: Data) async throws {
        try await withCheckedThrowingContinuation { (waiter: CheckedContinuation<Void, any Error>) in
            connection.send(content: data, completion: .contentProcessed { error in
                if let error { waiter.resume(throwing: error) } else { waiter.resume() }
            })
        }
    }
}

/// Lets exactly one caller through. A state handler or a ping can answer more
/// than one time, and a continuation takes one answer.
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
