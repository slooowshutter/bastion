import Foundation
import Network

// Card A404. The catcher: the small listener of the app on 127.0.0.1 that
// takes the redirect of one OAuth login (CONTRACTS-4.md 8.5). It is a
// loopback TCP port of the app, open only during one login; the rule "no
// loopback TCP port" of CONTRACTS.md 11.3 is a rule of the engine. Network
// framework only (`NWListener`); the browser is opened in MacApp.

/// What the redirect of a login page said, its query values percent-decoded
/// once. A value that is missing is empty.
public struct OAuthRedirect: Equatable, Sendable {
    public var code: String
    public var state: String
    /// `error` of the redirect, when the login page refused. Then `code` is
    /// usually empty.
    public var error: String

    public init(code: String, state: String, error: String) {
        self.code = code
        self.state = state
        self.error = error
    }
}

/// Why a catcher gave no redirect.
public enum OAuthCatcherError: Error, Equatable, Sendable {
    /// The listener did not start. The text is the cause, as the system gave it.
    case listen(String)
    /// The wait of the catcher passed with no redirect of the flow.
    case expired
    /// `stop` was called, or `redirect` before `start`.
    case stopped
}

/// One catcher for one login. One at a time in the app (8.5 rule 4).
public final class OAuthCatcher: Sendable {
    private let wait: TimeInterval
    private let state: CatcherState

    /// `wait`: the catcher closes by itself this long after `redirect` began
    /// to wait (card A971), the owner's time to log in once the page is open;
    /// and this long after `start` when the listener is not ready by then, or
    /// `redirect` has not begun to wait (card A971b). So it is open at most
    /// twice `wait`. The app passes `Limits.oauthLoginWait`; a test a short
    /// one (16.1).
    public convenience init(wait: TimeInterval) {
        self.init(wait: wait, idle: CatcherState.idle) { $0.start(queue: $1) }
    }

    /// A test's catcher: `idle`, how long a connection may send nothing before its request ends; `startListener`,
    /// what starts the listener (one that never starts is never ready).
    init(wait: TimeInterval, idle: TimeInterval, startListener: @escaping @Sendable (NWListener, DispatchQueue) -> Void) {
        self.wait = wait
        state = CatcherState(idle: idle, startListener: startListener)
    }

    /// Binds a TCP listener on `127.0.0.1` only (never another address),
    /// with a port that the system chooses, and returns that port once the
    /// listener is ready. The app sends it in `begin_mcp_login`. From then:
    /// - `GET /callback?…` whose `state` is the one given to `redirect`:
    ///   `200` with a short HTML page "You can close this tab and go back
    ///   to Pitwall.", then the listener closes and `redirect` returns.
    /// - `GET /callback` with another `state`, or with none: `400`, and the
    ///   catcher keeps waiting.
    /// - Another path or method: `404`.
    /// - A request whose bytes pass `Limits.oauthCatcherRequestMaxBytes`
    ///   before its head ends: the connection is closed with no answer.
    /// - Card A971b. A connection whose request head has not ended 5 seconds
    ///   after it opened: closed with no answer. A ninth connection at once,
    ///   or a ninth callback waiting for `redirect`: closed with no answer.
    /// - `wait` after `redirect` began to wait: the listener closes, and
    ///   `redirect` throws `.expired`. Card A971: not after `start`. Between
    ///   the two the app opens the page on the main actor, whose turn can come
    ///   late; the redirect cannot come before it, so that time is not the
    ///   login's. Card A971b: `wait` after `start`, a listener that is not
    ///   ready, or that no `redirect` waits on yet, closes too (`.expired`):
    ///   the port is never open more than twice `wait`, even when the flow
    ///   stops before it asks for the redirect and nobody calls `stop`.
    ///
    /// Throws `.listen` when the listener does not start.
    public func start() async throws -> UInt16 {
        let parameters = NWParameters.tcp
        // No address reuse: no other process may bind the same port beside us.
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener: NWListener
        do {
            listener = try NWListener(using: parameters)
        } catch {
            throw OAuthCatcherError.listen(String(describing: error))
        }
        return try await withCheckedThrowingContinuation { continuation in
            state.begin(listener: listener, wait: wait, continuation: continuation)
        }
    }

    /// Waits for the redirect of the flow with this `state` (read by the app
    /// from the query of `authorize_url`). A redirect that came before the
    /// call is not lost: it gets no answer until this call, then `200` when
    /// its `state` is this one and `400` when not. Throws `.expired` after
    /// the wait, `.stopped` after `stop`, with no `start`, or while another
    /// `redirect` waits.
    public func redirect(forState state: String) async throws -> OAuthRedirect {
        try await self.state.waitForRedirect(state: state)
    }

    /// Closes the listener and its connections. A `redirect` that waits
    /// throws `.stopped`. A second call does nothing.
    public func stop() {
        state.stop()
    }

    /// Whether the app may open `url` in the browser for a login of the
    /// server at `serverURL` (8.5 rule 2, 8.1): `https` with a host, or
    /// `http` with the host `127.0.0.1`, `[::1]` or `localhost` only when
    /// `serverURL` is itself such a loopback `http` URL. Any other scheme
    /// (`file`, `javascript`, a custom one), a URL with a user or password
    /// part, and a URL with no host: false.
    public static func mayOpen(_ url: URL, serverURL: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), let host = url.host, !host.isEmpty else {
            return false
        }
        // A user or password part can hide the real destination of a page.
        guard url.user == nil, url.password == nil else { return false }
        switch scheme {
        case "https":
            return true
        case "http":
            guard isLoopbackHost(host) else { return false }
            return isLoopbackServer(serverURL)
        default:
            return false
        }
    }

    private static func isLoopbackHost(_ host: String) -> Bool {
        var name = host.lowercased()
        if name.hasPrefix("["), name.hasSuffix("]") {
            name = String(name.dropFirst().dropLast())
        }
        return name == "127.0.0.1" || name == "::1" || name == "localhost"
    }

    private static func isLoopbackServer(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "http", let host = url.host, !host.isEmpty else {
            return false
        }
        guard url.user == nil, url.password == nil else { return false }
        return isLoopbackHost(host)
    }
}

/// The mutable state of one catcher. Every field is read and written under
/// `lock`; the Network callbacks run on `queue`.
private final class CatcherState: @unchecked Sendable {
    /// Card A971b. How long a connection may take to send its request head: a browser sends it at once.
    static let idle: TimeInterval = 5
    /// Card A971b. The connections open at once, and the callbacks that wait for `redirect`: a browser opens one or
    /// two. Any other process of the Mac can connect to the port; it gets no more than these.
    static let maxConnections = 8

    private let lock = NSLock()
    private let queue = DispatchQueue(label: "pitwall.oauth.catcher")
    private let idle: TimeInterval
    private let startListener: @Sendable (NWListener, DispatchQueue) -> Void

    private var listener: NWListener?
    private var wait: TimeInterval = 0
    private var connections: [ObjectIdentifier: NWConnection] = [:]
    /// The connections whose request head has ended: the idle limit is over for them.
    private var heard: Set<ObjectIdentifier> = []
    private var expectedState: String?
    private var started = false
    private var closed = false
    private var expired = false
    private var stopped = false
    private var buffered: OAuthRedirect?
    /// Callbacks that came before `redirect` gave the state. They wait for
    /// their answer until the state is known (8.5 rule 3).
    private var early: [(OAuthRedirect, NWConnection)] = []
    private var startContinuation: CheckedContinuation<UInt16, Error>?
    private var redirectContinuation: CheckedContinuation<OAuthRedirect, Error>?

    init(idle: TimeInterval, startListener: @escaping @Sendable (NWListener, DispatchQueue) -> Void) {
        self.idle = idle
        self.startListener = startListener
    }

    func begin(listener: NWListener, wait: TimeInterval, continuation: CheckedContinuation<UInt16, Error>) {
        lock.lock()
        self.listener = listener
        self.wait = wait
        startContinuation = continuation
        started = true
        lock.unlock()

        listener.stateUpdateHandler = { [weak self] newState in
            self?.listenerChanged(newState)
        }
        listener.newConnectionHandler = { [weak self] connection in
            self?.acceptConnection(connection)
        }
        startListener(listener, queue)
        // Card A971. The wait of the login starts with `redirect`; card A971b: by now the listener is ready and a
        // `redirect` waits, or the catcher ends. So the port is open twice `wait` at most.
        queue.asyncAfter(deadline: .now() + wait) { [weak self] in
            self?.expire(unlessWaiting: true)
        }
    }

    func waitForRedirect(state expected: String) async throws -> OAuthRedirect {
        try await withCheckedThrowingContinuation { continuation in
            lock.lock()
            // A second wait would leave the first one hanging.
            if !started || stopped || closed || expectedState != nil || redirectContinuation != nil {
                lock.unlock()
                continuation.resume(throwing: OAuthCatcherError.stopped)
                return
            }
            if expired {
                lock.unlock()
                continuation.resume(throwing: OAuthCatcherError.expired)
                return
            }
            expectedState = expected
            redirectContinuation = continuation
            let waiting = early
            early.removeAll()
            let wait = self.wait
            lock.unlock()
            // Card A971. The login's wait, from now: the page is open, the redirect may come.
            queue.asyncAfter(deadline: .now() + wait) { [weak self] in
                self?.expire()
            }
            for (redirect, connection) in waiting {
                answer(redirect, on: connection)
            }
        }
    }

    func stop() {
        lock.lock()
        if stopped {
            lock.unlock()
            return
        }
        stopped = true
        let (listener, connections, start, redirect) = closeLocked()
        lock.unlock()

        listener?.cancel()
        for connection in connections { connection.cancel() }
        start?.resume(throwing: OAuthCatcherError.stopped)
        redirect?.resume(throwing: OAuthCatcherError.stopped)
    }

    /// The caller holds the lock. Takes the listener and the connections away.
    private func closeLocked() -> (
        NWListener?,
        [NWConnection],
        CheckedContinuation<UInt16, Error>?,
        CheckedContinuation<OAuthRedirect, Error>?
    ) {
        let listener = self.listener
        self.listener = nil
        let connections = Array(self.connections.values)
        self.connections.removeAll()
        heard.removeAll()
        early.removeAll()
        let start = startContinuation
        startContinuation = nil
        let redirect = redirectContinuation
        redirectContinuation = nil
        return (listener, connections, start, redirect)
    }

    private func listenerChanged(_ newState: NWListener.State) {
        switch newState {
        case .ready:
            lock.lock()
            let continuation = startContinuation
            startContinuation = nil
            let port = listener?.port?.rawValue ?? 0
            lock.unlock()
            continuation?.resume(returning: port)
        case .failed(let error):
            lock.lock()
            let continuation = startContinuation
            startContinuation = nil
            lock.unlock()
            continuation?.resume(throwing: OAuthCatcherError.listen(String(describing: error)))
        default:
            break
        }
    }

    private func acceptConnection(_ connection: NWConnection) {
        lock.lock()
        let unusable = stopped || expired || closed || connections.count >= Self.maxConnections
        if !unusable {
            connections[ObjectIdentifier(connection)] = connection
        }
        lock.unlock()
        guard !unusable else {
            connection.cancel()
            return
        }
        // Card A971b. A connection that sends no request head in time is closed: it holds no place for long.
        queue.asyncAfter(deadline: .now() + idle) { [weak self] in
            self?.closeIfSilent(connection)
        }
        connection.stateUpdateHandler = { [weak self] newState in
            switch newState {
            case .ready:
                self?.receive(on: connection, buffer: Data())
            case .failed, .cancelled:
                self?.forget(connection)
            default:
                break
            }
        }
        connection.start(queue: queue)
    }

    private func forget(_ connection: NWConnection) {
        lock.lock()
        connections[ObjectIdentifier(connection)] = nil
        heard.remove(ObjectIdentifier(connection))
        lock.unlock()
    }

    private func markHeard(_ connection: NWConnection) {
        lock.lock()
        heard.insert(ObjectIdentifier(connection))
        lock.unlock()
    }

    private func closeIfSilent(_ connection: NWConnection) {
        lock.lock()
        let silent = connections[ObjectIdentifier(connection)] != nil && !heard.contains(ObjectIdentifier(connection))
        lock.unlock()
        guard silent else { return }
        connection.cancel()
        forget(connection)
    }

    private func receive(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, complete, error in
            guard let self else { return }
            var buffer = buffer
            if let data { buffer.append(data) }
            if buffer.count > Limits.oauthCatcherRequestMaxBytes {
                connection.cancel()
                self.forget(connection)
                return
            }
            if let headEnd = buffer.range(of: Data("\r\n\r\n".utf8)) {
                self.markHeard(connection)
                self.answer(head: buffer.subdata(in: buffer.startIndex..<headEnd.lowerBound), on: connection)
                return
            }
            if complete || error != nil {
                connection.cancel()
                self.forget(connection)
                return
            }
            self.receive(on: connection, buffer: buffer)
        }
    }

    private func answer(head: Data, on connection: NWConnection) {
        let text = String(decoding: head, as: UTF8.self)
        var firstLine = text.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
        if firstLine.hasSuffix("\r") { firstLine.removeLast() }
        let parts = firstLine.split(separator: " ", omittingEmptySubsequences: true)
        guard parts.count >= 2 else {
            send(status: 404, body: "", on: connection)
            return
        }
        let method = String(parts[0])
        let target = String(parts[1])
        let path = target.firstIndex(of: "?").map { String(target[target.startIndex..<$0]) } ?? target
        guard method == "GET", path == "/callback" else {
            send(status: 404, body: "", on: connection)
            return
        }
        let query = target.firstIndex(of: "?").map { String(target[target.index(after: $0)...]) } ?? ""
        let values = Self.queryValues(query)
        let redirect = OAuthRedirect(
            code: values["code"] ?? "",
            state: values["state"] ?? "",
            error: values["error"] ?? ""
        )
        lock.lock()
        let stateKnown = expectedState != nil
        let full = !stateKnown && early.count >= Self.maxConnections
        if !stateKnown, !full {
            early.append((redirect, connection))
        }
        lock.unlock()
        if full {
            connection.cancel()
            forget(connection)
        } else if stateKnown {
            answer(redirect, on: connection)
        }
    }

    /// Answers one callback once the state of the flow is known.
    private func answer(_ redirect: OAuthRedirect, on connection: NWConnection) {
        if accept(redirect) {
            send(status: 200, body: Self.page, on: connection) { [weak self] in
                self?.finish()
            }
        } else {
            send(status: 400, body: "", on: connection) { [weak self] in
                self?.forget(connection)
            }
        }
    }

    /// The caller holds no lock. True when this redirect is the one of the
    /// flow; then it is kept for `redirect`.
    private func accept(_ redirect: OAuthRedirect) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !stopped, !expired, !closed, buffered == nil else { return false }
        guard let expected = expectedState, redirect.state == expected else { return false }
        buffered = redirect
        return true
    }

    /// The callback of the accepted redirect: close the listener and every
    /// connection, and answer the `redirect` that waits.
    private func finish() {
        lock.lock()
        if closed {
            lock.unlock()
            return
        }
        closed = true
        let (listener, connections, _, redirect) = closeLocked()
        let result = buffered
        buffered = nil
        lock.unlock()

        listener?.cancel()
        for connection in connections { connection.cancel() }
        if let redirect, let result {
            redirect.resume(returning: result)
        }
    }

    /// `unlessWaiting`: not when the listener is ready and a `redirect` waits (its own wait ends it).
    private func expire(unlessWaiting: Bool = false) {
        lock.lock()
        if stopped || expired || closed || (unlessWaiting && startContinuation == nil && expectedState != nil) {
            lock.unlock()
            return
        }
        expired = true
        let (listener, connections, start, redirect) = closeLocked()
        lock.unlock()

        listener?.cancel()
        for connection in connections { connection.cancel() }
        redirect?.resume(throwing: OAuthCatcherError.expired)
        start?.resume(throwing: OAuthCatcherError.expired)
    }

    private func send(status: Int, body: String, on connection: NWConnection, done: (@Sendable () -> Void)? = nil) {
        let reason = status == 200 ? "OK" : status == 400 ? "Bad Request" : "Not Found"
        let bodyData = Data(body.utf8)
        var response = "HTTP/1.1 \(status) \(reason)\r\n"
        response += "Content-Type: text/html; charset=utf-8\r\n"
        response += "Content-Length: \(bodyData.count)\r\n"
        response += "Connection: close\r\n\r\n"
        var data = Data(response.utf8)
        data.append(bodyData)
        connection.send(content: data, completion: .contentProcessed { _ in
            connection.cancel()
            done?()
        })
    }

    /// The query values, percent-decoded once. A repeated name keeps its last
    /// value; a name with no value is empty.
    private static func queryValues(_ query: String) -> [String: String] {
        var values: [String: String] = [:]
        for pair in query.split(separator: "&", omittingEmptySubsequences: true) {
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            let name = decode(String(parts[0]))
            let value = parts.count > 1 ? decode(String(parts[1])) : ""
            values[name] = value
        }
        return values
    }

    private static func decode(_ text: String) -> String {
        text.removingPercentEncoding ?? text
    }

    private static let page = """
    <!doctype html><html><head><meta charset="utf-8"><title>Pitwall</title></head>\
    <body><p>You can close this tab and go back to Pitwall.</p></body></html>
    """
}
