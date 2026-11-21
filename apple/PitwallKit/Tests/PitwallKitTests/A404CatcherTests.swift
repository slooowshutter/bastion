import Foundation
import Network
import Testing

@testable import PitwallKit

// Acceptance tests of card A404: the OAuth catcher. The rules are in the
// doc comments of `Tools/OAuthCatcher.swift`. The catcher asks the system
// for a port; each test reads it from `start()`.

/// Sends `bytes` to `host:port` and reads until the other side closes, or
/// `seconds` pass. `nil`: the connection did not open.
private func exchange(_ host: String, _ port: UInt16, _ bytes: Data, seconds: Double = 5) async -> (reply: Data, closed: Bool)? {
    guard let nwPort = NWEndpoint.Port(rawValue: port) else { return nil }
    let connection = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: .tcp)
    let box = ExchangeBox()
    return await withCheckedContinuation { (waiter: CheckedContinuation<(reply: Data, closed: Bool)?, Never>) in
        box.waiter = waiter
        connection.stateUpdateHandler = { state in
            switch state {
            case .ready:
                connection.send(content: bytes, completion: .contentProcessed { _ in })
                read(connection, box)
            case .failed, .waiting:
                box.finish(nil)
                connection.cancel()
            default:
                break
            }
        }
        connection.start(queue: box.queue)
        box.queue.asyncAfter(deadline: .now() + seconds) {
            box.finish((box.data, false))
            connection.cancel()
        }
    }
}

private func read(_ connection: NWConnection, _ box: ExchangeBox) {
    connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, complete, error in
        if let data { box.data.append(data) }
        if complete || error != nil {
            box.finish((box.data, true))
            connection.cancel()
        } else {
            read(connection, box)
        }
    }
}

/// The state of one exchange, touched only on its queue.
private final class ExchangeBox: @unchecked Sendable {
    let queue = DispatchQueue(label: "a404.exchange")
    var data = Data()
    var waiter: CheckedContinuation<(reply: Data, closed: Bool)?, Never>?

    func finish(_ value: (reply: Data, closed: Bool)?) {
        waiter?.resume(returning: value)
        waiter = nil
    }
}

private func get(_ port: UInt16, _ target: String, method: String = "GET") async -> String? {
    let request = "\(method) \(target) HTTP/1.1\r\nHost: 127.0.0.1:\(port)\r\nConnection: close\r\n\r\n"
    guard let result = await exchange("127.0.0.1", port, Data(request.utf8)) else { return nil }
    return String(decoding: result.reply, as: UTF8.self)
}

private func status(_ reply: String?) -> Int? {
    guard let line = reply?.split(separator: "\r\n").first else { return nil }
    let parts = line.split(separator: " ")
    return parts.count >= 2 ? Int(parts[1]) : nil
}

@Test func a404_bindsLoopbackOnly() async throws {
    let catcher = OAuthCatcher(wait: 10)
    let port = try await catcher.start()
    #expect(port != 0)
    #expect(await exchange("127.0.0.1", port, Data("GET /other HTTP/1.1\r\nHost: x\r\n\r\n".utf8)) != nil)
    // Not on the IPv6 loopback, and not on any other address of this Mac.
    let other = await exchange("::1", port, Data("GET /other HTTP/1.1\r\n\r\n".utf8), seconds: 2)
    #expect(other == nil || other?.reply.isEmpty == true, "the catcher answers on ::1")
    catcher.stop()
}

@Test func a404_goodCallbackGivesCodeAndCloses() async throws {
    let catcher = OAuthCatcher(wait: 10)
    let port = try await catcher.start()
    let waiting = Task { try await catcher.redirect(forState: "s-123") }
    let reply = await get(port, "/callback?code=c%2F1%2B2&state=s-123")
    #expect(status(reply) == 200)
    #expect(reply?.contains("You can close this tab and go back to Bastion.") == true)
    let redirect = try await waiting.value
    #expect(redirect == OAuthRedirect(code: "c/1+2", state: "s-123", error: ""))
    // The listener is closed: nothing answers any more.
    try await Task.sleep(for: .milliseconds(100))
    let after = await exchange("127.0.0.1", port, Data("GET /callback?state=s-123 HTTP/1.1\r\n\r\n".utf8), seconds: 2)
    #expect(after == nil || after?.reply.isEmpty == true)
    catcher.stop()
}

@Test func a404_otherStateGets400AndWaits() async throws {
    let catcher = OAuthCatcher(wait: 10)
    let port = try await catcher.start()
    let waiting = Task { try await catcher.redirect(forState: "right") }
    #expect(status(await get(port, "/callback?code=x&state=wrong")) == 400)
    #expect(status(await get(port, "/callback?code=x")) == 400)
    // Still waiting: the right state is taken after.
    #expect(status(await get(port, "/callback?code=good&state=right")) == 200)
    #expect(try await waiting.value.code == "good")
    catcher.stop()
}

@Test func a404_otherPathGets404() async throws {
    let catcher = OAuthCatcher(wait: 10)
    let port = try await catcher.start()
    let waiting = Task { try await catcher.redirect(forState: "s") }
    #expect(status(await get(port, "/")) == 404)
    #expect(status(await get(port, "/favicon.ico")) == 404)
    #expect(status(await get(port, "/callback?code=x&state=s", method: "POST")) == 404)
    #expect(status(await get(port, "/callback?code=x&state=s")) == 200)
    #expect(try await waiting.value.state == "s")
    catcher.stop()
}

@Test func a404_errorIsPassed() async throws {
    let catcher = OAuthCatcher(wait: 10)
    let port = try await catcher.start()
    let waiting = Task { try await catcher.redirect(forState: "s") }
    #expect(status(await get(port, "/callback?error=access_denied&error_description=No%20thanks&state=s")) == 200)
    #expect(try await waiting.value == OAuthRedirect(code: "", state: "s", error: "access_denied"))
    catcher.stop()
}

@Test func a404_tooLargeRequestIsClosed() async throws {
    let catcher = OAuthCatcher(wait: 10)
    let port = try await catcher.start()
    let waiting = Task { try await catcher.redirect(forState: "s") }
    let filler = String(repeating: "a", count: Limits.oauthCatcherRequestMaxBytes + 10)
    let big = "GET /callback?code=x&state=s HTTP/1.1\r\nX-Fill: \(filler)\r\n\r\n"
    let result = await exchange("127.0.0.1", port, Data(big.utf8))
    #expect(result?.closed == true && result?.reply.isEmpty == true, "the catcher answered a request that is too large")
    // It keeps waiting for a good one.
    #expect(status(await get(port, "/callback?code=y&state=s")) == 200)
    #expect(try await waiting.value.code == "y")
    catcher.stop()
}

@Test func a404_closesAfterTheWait() async throws {
    let catcher = OAuthCatcher(wait: 0.3)
    let port = try await catcher.start()
    let started = ContinuousClock.now
    await #expect(throws: OAuthCatcherError.expired) { try await catcher.redirect(forState: "s") }
    #expect(ContinuousClock.now - started < .seconds(5))
    let after = await exchange("127.0.0.1", port, Data("GET /callback?code=x&state=s HTTP/1.1\r\n\r\n".utf8), seconds: 2)
    #expect(after == nil || after?.reply.isEmpty == true)
    catcher.stop()
}

@Test func a404_mayOpenOnlyHttpsOrLoopbackForLoopback() throws {
    let remote = try #require(URL(string: "https://mcp.notion.com/mcp"))
    let loopback = try #require(URL(string: "http://127.0.0.1:8123/mcp"))
    func url(_ text: String) throws -> URL { try #require(URL(string: text)) }

    #expect(OAuthCatcher.mayOpen(try url("https://mcp.notion.com/authorize?state=x"), serverURL: remote))
    #expect(OAuthCatcher.mayOpen(try url("https://login.example.com/oauth"), serverURL: loopback))
    for local in ["http://127.0.0.1:8123/authorize", "http://localhost:9/a", "http://[::1]:9/a"] {
        #expect(OAuthCatcher.mayOpen(try url(local), serverURL: loopback), "\(local)")
        #expect(!OAuthCatcher.mayOpen(try url(local), serverURL: remote), "\(local) for a remote server")
    }
    for bad in [
        "http://mcp.notion.com/authorize", "file:///etc/passwd", "javascript:alert(1)", "vnc://home-mac", "pitwall://x",
        "https://user:pass@mcp.notion.com/authorize", "https:///nohost",
    ] {
        #expect(!OAuthCatcher.mayOpen(try url(bad), serverURL: remote), "\(bad)")
        #expect(!OAuthCatcher.mayOpen(try url(bad), serverURL: loopback), "\(bad) for a loopback server")
    }
    // A loopback http server counts only with http on a loopback host.
    #expect(!OAuthCatcher.mayOpen(try url("http://127.0.0.1:1/a"), serverURL: try url("https://127.0.0.1:8123/mcp")))
}
