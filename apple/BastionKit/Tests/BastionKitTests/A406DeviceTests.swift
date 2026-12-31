import Foundation
import Testing

@testable import BastionKit

// Acceptance tests of card A406: the device tool on the Mac in front of the
// owner (CONTRACTS-4.md 14.2, 14.4, 14.6). The connection part runs against
// a scripted host in memory that can drop a connection; the rest drives
// `DeviceRequests` and `DeviceAllowList` directly, with a clock of the test.

private let fast = ConnectionTiming(pingInterval: 30, handshakeTimeout: 5, probeTimeout: 0.2, reconnectDelays: [0])

/// A host in memory. Each dial is a new link; `cut` drops one. It logs what
/// it got as short texts ("register:<name>", "unregister",
/// "subscribe:device", "unsubscribe:device"), with the link number.
private actor DeviceHost {
    private struct Link {
        var queue: [Data?] = []
        var waiter: CheckedContinuation<Data?, Never>?
        var open = true
        var deviceHandle: UInt32?
    }

    private var links: [Link] = []
    private(set) var log: [(link: Int, text: String)] = []
    var hostID = "host-1"
    var hostOffsetMs: Int64 = 0
    var pending: [BNDeviceRunRequest] = []

    func set(hostID: String) { self.hostID = hostID }
    func set(pending: [BNDeviceRunRequest]) { self.pending = pending }

    var linkCount: Int { links.count }

    func texts(link: Int? = nil) -> [String] {
        log.filter { link == nil || $0.link == link }.map(\.text)
    }

    func dial() -> Int {
        links.append(Link())
        return links.count - 1
    }

    func next(_ link: Int) async -> Data? {
        if !links[link].queue.isEmpty { return links[link].queue.removeFirst() }
        guard links[link].open else { return nil }
        return await withCheckedContinuation { links[link].waiter = $0 }
    }

    private func push(_ link: Int, _ frame: Data?) {
        if let waiter = links[link].waiter {
            links[link].waiter = nil
            waiter.resume(returning: frame)
        } else {
            links[link].queue.append(frame)
        }
    }

    private func send(_ link: Int, _ message: BNHostMessage) {
        if let frame = try? FrameCodec.encode(message) { push(link, frame) }
    }

    func cut(_ link: Int) {
        guard links[link].open else { return }
        links[link].open = false
        push(link, nil)
    }

    /// Sends a device request on the last link that holds a `device` subscription.
    func push(request: BNDeviceRunRequest) {
        guard let link = links.indices.last(where: { links[$0].open && links[$0].deviceHandle != nil }),
            let handle = links[link].deviceHandle
        else { return }
        var message = BNHostMessage()
        message.deviceEvent.handle = handle
        message.deviceEvent.request = request
        send(link, message)
    }

    func received(_ link: Int, _ frame: Data) throws {
        guard links[link].open else { throw TransportError.notConnected("cut") }
        guard case .message(let message)? = try? FrameCodec.decodeFromClient(frame) else { return }
        var reply = BNHostMessage()
        switch message.body {
        case .hello:
            reply.welcome.protocol = 1
            reply.welcome.hostID = hostID
            reply.welcome.hostTimeMs = UInt64(Int64(Date().timeIntervalSince1970 * 1000) + hostOffsetMs)
        case .ping(let ping):
            reply.pong.nonce = ping.nonce
        case .subscribe(let subscribe):
            reply.resumeReset.handle = subscribe.handle
            reply.resumeReset.epoch = 1
            reply.resumeReset.reason = .snapshotOnly
            switch subscribe.stream {
            case "device":
                log.append((link, "subscribe:device"))
                links[link].deviceHandle = subscribe.handle
                reply.resumeReset.device.pending = pending
            case "host":
                reply.resumeReset.host.seq = 0
            default:
                return
            }
        case .unsubscribe(let unsubscribe):
            if links[link].deviceHandle == unsubscribe.handle {
                links[link].deviceHandle = nil
                log.append((link, "unsubscribe:device"))
            }
            return
        case .command(let command):
            reply.commandResult.commandID = command.commandID
            switch command.body {
            case .registerDevice(let register)?:
                log.append((link, "register:\(register.name)"))
                var device = BNDeviceTool()
                device.deviceID = "d"
                device.name = register.name
                reply.commandResult.device = device
            case .unregisterDevice?:
                log.append((link, "unregister"))
                reply.commandResult.done = BNDone()
            default:
                reply.commandResult.done = BNDone()
            }
        default:
            return
        }
        send(link, reply)
    }
}

private struct DeviceDialer: TransportDialer {
    let host: DeviceHost
    func dial() async throws -> any Transport { DeviceTransport(host: host, link: await host.dial()) }
}

private struct DeviceTransport: Transport {
    let host: DeviceHost
    let link: Int
    func send(_ frame: Data) async throws { try await host.received(link, frame) }
    func receive() async throws -> Data? { await host.next(link) }
    func close() async { await host.cut(link) }
}

/// What `deviceEvents` gave, as short texts.
private actor Seen {
    private(set) var texts: [String] = []
    func add(_ event: DeviceStreamEvent) {
        switch event {
        case .reset(let pending, _): texts.append("reset:\(pending.map(\.requestID).joined(separator: ","))")
        case .event(let event):
            switch event.event {
            case .request(let request)?: texts.append("request:\(request.requestID)")
            case .cancelled(let id)?: texts.append("cancelled:\(id)")
            case nil: texts.append("event")
            }
        case .disconnected: texts.append("disconnected")
        case .otherHost(let hostID): texts.append("otherHost:\(hostID)")
        case .ended(let code, _): texts.append("ended:\(code)")
        }
    }
}

private func started(_ host: DeviceHost, _ switches: DeviceToolSwitches, expectedHostID: String = "") async -> (Connection, Seen) {
    let connection = Connection(dialer: DeviceDialer(host: host), credentials: Credentials(deviceID: "d", token: "t", build: "b"), timing: fast)
    let seen = Seen()
    Task { for await event in connection.deviceEvents { await seen.add(event) } }
    await connection.setDeviceTool(switches, name: "studio", expectedHostID: expectedHostID)
    await connection.start()
    return (connection, seen)
}

/// Polls `check` until it is true, for at most `seconds`.
private func until(_ seconds: Double = 3, _ check: () async -> Bool) async -> Bool {
    let end = Date().addingTimeInterval(seconds)
    while Date() < end {
        if await check() { return true }
        try? await Task.sleep(for: .milliseconds(20))
    }
    return await check()
}

private func request(_ id: String, command: String = "hostname", cwd: String = "", timeoutS: UInt32 = 30, expiresMs: UInt64 = 0) -> BNDeviceRunRequest {
    var request = BNDeviceRunRequest()
    request.requestID = id
    request.command = command
    request.cwd = cwd
    request.timeoutS = timeoutS
    request.chatTitle = "Fix the build"
    request.workspaceName = "bastion"
    request.agentName = "Claude Code"
    request.expiresMs = expiresMs == 0 ? UInt64((now.timeIntervalSince1970 + 1_000) * 1000) : expiresMs
    return request
}

private func requestEvent(_ request: BNDeviceRunRequest) -> BNDeviceEvent {
    var event = BNDeviceEvent()
    event.request = request
    return event
}

private func cancelledEvent(_ id: String) -> BNDeviceEvent {
    var event = BNDeviceEvent()
    event.cancelled = id
    return event
}

private let now = Date(timeIntervalSince1970: 1_800_000_000)
private let home = HostRecord(id: "rec-home", name: "Home Mac", shortName: "Home", colorHex: "#4f8cff", endpoint: .local(socketPath: "/tmp/h"), deviceID: "d1")
private let work = HostRecord(id: "rec-work", name: "Work Mac", shortName: "Work", colorHex: "#ff8c4f", endpoint: .local(socketPath: "/tmp/w"), deviceID: "d2")

private func allowFile() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("a406-\(UUID().uuidString)/Bastion/device-allow.json")
}

@MainActor
private func requests(
    _ switches: DeviceToolSwitches = DeviceToolSwitches(enabled: true), file: URL = allowFile(), wait: TimeInterval = 300,
    clock: @escaping @Sendable () -> Date = { now }
) throws -> DeviceRequests {
    let requests = DeviceRequests(wait: wait, allowList: try DeviceAllowList(file: file), clock: clock)
    for record in [home, work] { _ = requests.setSwitches(switches, hostRecord: record.id) }
    _ = requests.reset(hostRecord: home, pending: [], hostOffset: 0)
    _ = requests.reset(hostRecord: work, pending: [], hostOffset: 0)
    return requests
}

private func failed(_ id: String, _ error: String) -> DeviceAction {
    var result = BNDeviceRunResult()
    result.error = error
    return .answer(requestID: id, decision: .failed, result: result)
}

private func isShow(_ actions: [DeviceAction], _ id: String) -> Bool {
    actions.contains { if case .show(let card) = $0 { card.request.requestID == id } else { false } }
}

private func card(_ actions: [DeviceAction]) -> DeviceCard? {
    for action in actions { if case .show(let card) = action { return card } }
    return nil
}

// MARK: - The connection

@Test func a406_requestsOnlyWhenSwitchOn() async throws {
    let host = DeviceHost()
    let (connection, seen) = await started(host, DeviceToolSwitches(enabled: false))
    #expect(await until { await host.texts().contains("unregister") })
    await host.push(request: request("r0"))
    try await Task.sleep(for: .milliseconds(200))
    #expect(!(await host.texts().contains("subscribe:device")))
    #expect(await seen.texts.isEmpty)

    // On while ready: register, then the subscribe, then the requests.
    await connection.setDeviceTool(DeviceToolSwitches(enabled: true), name: "studio", expectedHostID: "")
    #expect(await until { await seen.texts.contains("reset:") })
    let texts = await host.texts()
    #expect(texts.firstIndex(of: "register:studio").map { $0 < (texts.firstIndex(of: "subscribe:device") ?? -1) } == true, "\(texts)")
    await host.push(request: request("r1"))
    #expect(await until { await seen.texts.contains("request:r1") })

    // Off again: the subscribe goes and the requests stop.
    await connection.setDeviceTool(DeviceToolSwitches(enabled: false), name: "studio", expectedHostID: "")
    #expect(await until { await host.texts().contains("unsubscribe:device") })
    await host.push(request: request("r2"))
    try await Task.sleep(for: .milliseconds(200))
    #expect(!(await seen.texts.contains("request:r2")))

    // And `DeviceRequests` takes no request of a host whose switch is off.
    let off = try await requests(DeviceToolSwitches(enabled: false))
    #expect(await off.receive(hostRecord: home, event: requestEvent(request("r3"))).isEmpty)
    #expect(await off.cards(hostRecord: home.id).isEmpty)
    await connection.stop()
}

@Test func a406_unregisterAtConnectWhenOff() async throws {
    let host = DeviceHost()
    let (connection, _) = await started(host, DeviceToolSwitches(enabled: false))
    #expect(await until { await host.texts(link: 0) == ["unregister"] })
    await host.cut(0)
    #expect(await until { await host.texts(link: 1) == ["unregister"] })
    let all = await host.texts()
    #expect(!all.contains("subscribe:device") && !all.contains { $0.hasPrefix("register:") })
    await connection.stop()
}

@Test func a406_otherHostIdIsRefused() async throws {
    let host = DeviceHost()
    await host.set(hostID: "host-2")
    let (connection, seen) = await started(host, DeviceToolSwitches(enabled: true), expectedHostID: "host-1")
    #expect(await until { await seen.texts.contains("otherHost:host-2") })
    try await Task.sleep(for: .milliseconds(200))
    // Nothing of the device tool is sent to a host that says another ID.
    #expect(await host.texts().isEmpty)
    await connection.stop()
}

@Test func a406_reRegistersOnConnect() async throws {
    let host = DeviceHost()
    await host.set(pending: [request("r1")])
    let (connection, seen) = await started(host, DeviceToolSwitches(enabled: true), expectedHostID: "host-1")
    #expect(await until { await host.texts(link: 0) == ["register:studio", "subscribe:device"] })
    #expect(await until { await seen.texts.contains("reset:r1") })
    await host.cut(0)
    #expect(await until { await host.texts(link: 1) == ["register:studio", "subscribe:device"] })
    #expect(await until { await seen.texts.filter { $0 == "reset:r1" }.count == 2 })
    let texts = await seen.texts
    #expect(texts.firstIndex(of: "disconnected").map { $0 < (texts.lastIndex(of: "reset:r1") ?? -1) } == true, "\(texts)")
    await connection.stop()
}

// MARK: - The checks and the cards

@MainActor @Test func a406_badRequestFailsWithoutCard() throws {
    let requests = try requests()
    let long = String(repeating: "a", count: Limits.deviceCommandMaxBytes + 1)
    let longFolder = "/" + String(repeating: "f", count: Limits.deviceCwdMaxBytes)
    let maxTimeout = UInt32(Limits.deviceRunMaxTimeout)
    let cases: [(BNDeviceRunRequest, String)] = [
        (request("b1", command: ""), "The command is empty."),
        (request("b2", command: long), "The command is longer than \(Limits.deviceCommandMaxBytes) bytes."),
        (request("b3", command: "echo a\u{0}b"), "The command holds a NUL."),
        (request("b4", cwd: longFolder), "The folder is longer than \(Limits.deviceCwdMaxBytes) bytes."),
        (request("b5", timeoutS: 0), "The time limit is not 1 to \(maxTimeout) seconds."),
        (request("b6", timeoutS: maxTimeout + 1), "The time limit is not 1 to \(maxTimeout) seconds."),
    ]
    for (bad, text) in cases {
        #expect(requests.receive(hostRecord: home, event: requestEvent(bad)) == [failed(bad.requestID, text)], "\(text)")
    }
    #expect(requests.cards(hostRecord: home.id).isEmpty)
    // At the limits it shows.
    let atLimit = request("ok", command: String(repeating: "a", count: Limits.deviceCommandMaxBytes), timeoutS: maxTimeout)
    #expect(isShow(requests.receive(hostRecord: home, event: requestEvent(atLimit)), "ok"))
}

@MainActor @Test func a406_allowListExactMatchRunsWithoutCard() throws {
    let file = allowFile()
    var list = try DeviceAllowList(file: file)
    try list.add(hostRecord: home.id, command: "caf\u{E9} --list", cwd: "~/src", now: now)
    let requests = try requests(DeviceToolSwitches(enabled: true, allowAlways: true), file: file)
    let exact = request("r1", command: "caf\u{E9} --list", cwd: "~/src")
    #expect(requests.receive(hostRecord: home, event: requestEvent(exact)) == [.run(exact, .allowedByList), .notify("Home ran caf\u{E9} --list")])
    #expect(requests.cards(hostRecord: home.id).isEmpty)
    // Byte for byte: a trailing space, another folder, and the decomposed é all show a card.
    let near = [
        request("r2", command: "caf\u{E9} --list ", cwd: "~/src"), request("r3", command: "caf\u{E9} --list", cwd: "~/src/"),
        request("r4", command: "cafe\u{301} --list", cwd: "~/src"), request("r5", command: "CAF\u{C9} --list", cwd: "~/src"),
    ]
    for other in near {
        #expect(isShow(requests.receive(hostRecord: home, event: requestEvent(other)), other.requestID), "\(other.command)")
    }
}

@MainActor @Test func a406_allowListNeedsAlwaysSwitch() throws {
    let file = allowFile()
    var list = try DeviceAllowList(file: file)
    try list.add(hostRecord: home.id, command: "hostname", cwd: "", now: now)
    let requests = try requests(DeviceToolSwitches(enabled: true, allowAlways: false), file: file)
    let shown = card(requests.receive(hostRecord: home, event: requestEvent(request("r1"))))
    #expect(shown?.offersAlways == false && shown?.listFull == false)
    // "Always" is not a button of that card.
    #expect(requests.answer(requestID: "r1", decision: .always).isEmpty)
    // Turning "Always" on shows the card again with the button.
    let again = requests.setSwitches(DeviceToolSwitches(enabled: true, allowAlways: true), hostRecord: home.id)
    #expect(card(again)?.offersAlways == true)
}

@MainActor @Test func a406_allowListKeyedByHostRecord() throws {
    let file = allowFile()
    var list = try DeviceAllowList(file: file)
    try list.add(hostRecord: home.id, command: "hostname", cwd: "", now: now)
    #expect(list.contains(hostRecord: home.id, command: "hostname", cwd: ""))
    #expect(!list.contains(hostRecord: work.id, command: "hostname", cwd: ""))
    let requests = try requests(DeviceToolSwitches(enabled: true, allowAlways: true), file: file)
    #expect(isShow(requests.receive(hostRecord: work, event: requestEvent(request("r1"))), "r1"))
    #expect(requests.receive(hostRecord: home, event: requestEvent(request("r2"))).contains(.run(request("r2"), .allowedByList)))
}

@MainActor @Test func a406_runByListNotifies() throws {
    let command = "echo \u{202E}" + String(repeating: "x", count: 120)
    let file = allowFile()
    var list = try DeviceAllowList(file: file)
    try list.add(hostRecord: home.id, command: command, cwd: "", now: now)
    let requests = try requests(DeviceToolSwitches(enabled: true, allowAlways: true), file: file)
    let actions = requests.receive(hostRecord: home, event: requestEvent(request("r1", command: command)))
    let shown = String(DeviceRequests.escaped(command).prefix(80))
    #expect(shown.hasPrefix("echo \\u{202E}xx"))
    #expect(actions.last == .notify("Home ran \(shown)"))
    // The answer of the run comes from `ran`, and is kept.
    var result = BNDeviceRunResult()
    result.exitCode = 0
    #expect(requests.ran(requestID: "r1", decision: .allowedByList, result: result) == [.answer(requestID: "r1", decision: .allowedByList, result: result)])
    // A Local engine that could not run it: `FAILED` with its fixed text.
    #expect(requests.ran(requestID: "r9", decision: .runOnce, result: nil) == [failed("r9", "The Local engine could not run it.")])
}

@MainActor @Test func a406_alwaysAddsEntry() throws {
    let file = allowFile()
    let requests = try requests(DeviceToolSwitches(enabled: true, allowAlways: true), file: file)
    let asked = request("r1", command: "ls -la", cwd: "/tmp")
    #expect(card(requests.receive(hostRecord: home, event: requestEvent(asked)))?.offersAlways == true)
    #expect(requests.answer(requestID: "r1", decision: .always) == [.remove("r1"), .run(asked, .always)])
    #expect(requests.allowList.contains(hostRecord: home.id, command: "ls -la", cwd: "/tmp"))
    let read = try DeviceAllowList(file: file)
    #expect(read.entries(hostRecord: home.id) == [DeviceAllowList.Entry(hostRecord: home.id, command: "ls -la", cwd: "/tmp", addedMs: 1_800_000_000_000)])
    // The next same request runs by the list.
    #expect(requests.receive(hostRecord: home, event: requestEvent(request("r2", command: "ls -la", cwd: "/tmp"))).first == .run(request("r2", command: "ls -la", cwd: "/tmp"), .allowedByList))
}

@MainActor @Test func a406_listFullTurnsAlwaysOff() throws {
    let file = allowFile()
    var list = try DeviceAllowList(file: file)
    for index in 0..<Limits.deviceAllowMax { try list.add(hostRecord: home.id, command: "echo \(index)", cwd: "", now: now) }
    #expect(list.isFull(hostRecord: home.id) && !list.isFull(hostRecord: work.id))
    #expect(throws: (any Error).self) { try list.add(hostRecord: home.id, command: "one more", cwd: "", now: now) }
    let requests = try requests(DeviceToolSwitches(enabled: true, allowAlways: true), file: file)
    let shown = card(requests.receive(hostRecord: home, event: requestEvent(request("r1"))))
    #expect(shown?.offersAlways == false && shown?.listFull == true)
    #expect(requests.answer(requestID: "r1", decision: .always).isEmpty)
    #expect(card(requests.receive(hostRecord: work, event: requestEvent(request("r2"))))?.offersAlways == true)
}

@MainActor @Test func a406_answeredRequestIsNotRunAgain() throws {
    let requests = try requests()
    let denied = request("r1")
    _ = requests.receive(hostRecord: home, event: requestEvent(denied))
    #expect(requests.answer(requestID: "r1", decision: .deny) == [.remove("r1"), .answer(requestID: "r1", decision: .deny, result: nil)])
    // The host sends it again after a drop: the same answer, no card, no run.
    #expect(requests.reset(hostRecord: home, pending: [denied], hostOffset: 0) == [.answer(requestID: "r1", decision: .deny, result: nil)])

    let ran = request("r2")
    _ = requests.receive(hostRecord: home, event: requestEvent(ran))
    #expect(requests.answer(requestID: "r2", decision: .runOnce) == [.remove("r2"), .run(ran, .runOnce)])
    var result = BNDeviceRunResult()
    result.exitCode = 0
    result.output = "studio\n"
    _ = requests.ran(requestID: "r2", decision: .runOnce, result: result)
    #expect(requests.receive(hostRecord: home, event: requestEvent(ran)) == [.answer(requestID: "r2", decision: .runOnce, result: result)])
    #expect(requests.cards(hostRecord: home.id).isEmpty)
    // A second click on a card that is gone does nothing.
    #expect(requests.answer(requestID: "r2", decision: .runOnce).isEmpty)
}

// Finding 17 of the second check: a request that the host sends again
// while it runs (the connection dropped during the run) shows no second card.
@MainActor @Test func a406_requestAgainDuringRunIsNotShown() throws {
    let requests = try requests()
    let running = request("r1")
    _ = requests.receive(hostRecord: home, event: requestEvent(running))
    #expect(requests.answer(requestID: "r1", decision: .runOnce) == [.remove("r1"), .run(running, .runOnce)])
    requests.disconnected(hostRecord: home.id)
    #expect(requests.reset(hostRecord: home, pending: [running], hostOffset: 0).isEmpty)
    #expect(requests.receive(hostRecord: home, event: requestEvent(running)).isEmpty)
    #expect(requests.cards(hostRecord: home.id).isEmpty)
    // Its answer goes when the run ends.
    var result = BNDeviceRunResult()
    result.exitCode = 0
    #expect(requests.ran(requestID: "r1", decision: .runOnce, result: result) == [.answer(requestID: "r1", decision: .runOnce, result: result)])
}

@MainActor @Test func a406_resetReplacesTheCards() throws {
    let requests = try requests()
    _ = requests.receive(hostRecord: home, event: requestEvent(request("r1")))
    _ = requests.receive(hostRecord: home, event: requestEvent(request("r2")))
    _ = requests.receive(hostRecord: work, event: requestEvent(request("w1")))
    let actions = requests.reset(hostRecord: home, pending: [request("r2"), request("r3")], hostOffset: 0)
    #expect(actions.first == .remove("r1"))
    #expect(isShow(actions, "r3") && !isShow(actions, "r2"))
    #expect(requests.cards(hostRecord: home.id).map(\.request.requestID) == ["r2", "r3"])
    #expect(requests.cards(hostRecord: work.id).map(\.request.requestID) == ["w1"])
}

@MainActor @Test func a406_appCapsCardsPerHost() throws {
    let requests = try requests()
    for index in 0..<Limits.devicePendingMax {
        #expect(isShow(requests.receive(hostRecord: home, event: requestEvent(request("r\(index)"))), "r\(index)"))
    }
    #expect(requests.receive(hostRecord: home, event: requestEvent(request("more"))) == [failed("more", "Too many requests.")])
    #expect(requests.cards(hostRecord: home.id).map(\.request.requestID) == (0..<Limits.devicePendingMax).map { "r\($0)" })
    #expect(isShow(requests.receive(hostRecord: work, event: requestEvent(request("w1"))), "w1"))
}

@MainActor @Test func a406_expiredRequestIsNotRun() throws {
    let requests = try requests()
    let margin = Limits.deviceReplyMargin
    // By the clock of the host (100 s ahead), one second short of timeout + margin.
    let expires = UInt64((now.timeIntervalSince1970 + 100 + 30 + margin - 1) * 1000)
    let late = request("r1", timeoutS: 30, expiresMs: expires)
    _ = requests.reset(hostRecord: home, pending: [late], hostOffset: 100)
    #expect(requests.answer(requestID: "r1", decision: .runOnce) == [.remove("r1"), failed("r1", "The request expired.")])
    // The same request with the clocks equal has time left: it runs.
    _ = requests.reset(hostRecord: work, pending: [request("w1", timeoutS: 30, expiresMs: expires)], hostOffset: 0)
    #expect(requests.answer(requestID: "w1", decision: .runOnce) == [.remove("w1"), .run(request("w1", timeoutS: 30, expiresMs: expires), .runOnce)])
}

@MainActor @Test func a406_noRunWhileDisconnected() throws {
    let requests = try requests()
    _ = requests.receive(hostRecord: home, event: requestEvent(request("r1")))
    _ = requests.receive(hostRecord: home, event: requestEvent(request("r2")))
    requests.disconnected(hostRecord: home.id)
    #expect(requests.cards(hostRecord: home.id).count == 2)
    #expect(requests.answer(requestID: "r1", decision: .runOnce) == [.remove("r1"), failed("r1", "The request expired.")])
    // After the next reset the connection is up again.
    _ = requests.reset(hostRecord: home, pending: [request("r2")], hostOffset: 0)
    #expect(requests.answer(requestID: "r2", decision: .runOnce) == [.remove("r2"), .run(request("r2"), .runOnce)])
}

@MainActor @Test func a406_noAnswerAfterWait() async throws {
    let requests = try requests(wait: 0.3, clock: { Date() })
    var got: [DeviceAction] = []
    requests.onTimeout = { got += $0 }
    let started = Date()
    #expect(isShow(requests.receive(hostRecord: home, event: requestEvent(request("r1"))), "r1"))
    while got.isEmpty && Date().timeIntervalSince(started) < 30 { try await Task.sleep(for: .milliseconds(20)) }
    #expect(got == [.remove("r1"), .answer(requestID: "r1", decision: .noAnswer, result: nil)])
    #expect(Date().timeIntervalSince(started) >= 0.3)
    #expect(requests.cards(hostRecord: home.id).isEmpty)
    #expect(requests.answer(requestID: "r1", decision: .runOnce).isEmpty)
}

@MainActor @Test func a406_cancelledRemovesCard() throws {
    let requests = try requests()
    _ = requests.receive(hostRecord: home, event: requestEvent(request("r1")))
    #expect(requests.receive(hostRecord: home, event: cancelledEvent("r1")) == [.remove("r1")])
    #expect(requests.receive(hostRecord: home, event: cancelledEvent("nope")).isEmpty)
    #expect(requests.cards(hostRecord: home.id).isEmpty)
    #expect(requests.answer(requestID: "r1", decision: .runOnce).isEmpty)
}

@MainActor @Test func a406_controlCharactersShownEscaped() throws {
    #expect(DeviceRequests.escaped("a\u{0}b\u{7}c\td\ne\u{1B}[31m\u{7F}") == "a\\u{0000}b\\u{0007}c\\td\\n\ne\\u{001B}[31m\\u{007F}")
    #expect(DeviceRequests.escaped("echo \\n 'x'") == "echo \\n 'x'")
    #expect(DeviceRequests.escaped("caf\u{E9} \u{1F600}") == "caf\u{E9} \u{1F600}")
    let requests = try requests()
    let shown = card(requests.receive(hostRecord: home, event: requestEvent(request("r1", command: "ls\n\u{7}rm\n"))))
    #expect(shown?.shownCommand == "ls\\n\n\\u{0007}rm\\n\n")
    #expect(shown?.byteCount == 7 && shown?.lineCount == 2)
    #expect(shown?.hostShortName == "Home" && shown?.hostColorHex == "#4f8cff" && shown?.shownAt == now)
}

@MainActor @Test func a406_bidiCharactersShownEscaped() throws {
    let pairs: [(String, String)] = [
        ("\u{202E}", "\\u{202E}"), ("\u{2066}", "\\u{2066}"), ("\u{2067}", "\\u{2067}"), ("\u{2068}", "\\u{2068}"),
        ("\u{2069}", "\\u{2069}"), ("\u{200B}", "\\u{200B}"), ("\u{200D}", "\\u{200D}"), ("\u{FEFF}", "\\u{FEFF}"),
        ("\u{2028}", "\\u{2028}"), ("\u{2029}", "\\u{2029}"), ("\u{E0041}", "\\u{E0041}"),
    ]
    for (raw, shown) in pairs {
        #expect(DeviceRequests.escaped("rm \(raw)x") == "rm \(shown)x", "\(shown)")
    }
}

@MainActor @Test func a406_allowFileMode0600() throws {
    let file = allowFile()
    #expect(!FileManager.default.fileExists(atPath: file.deletingLastPathComponent().path))
    var list = try DeviceAllowList(file: file)
    #expect(list.entries(hostRecord: home.id).isEmpty)
    try list.add(hostRecord: home.id, command: "hostname", cwd: "", now: now)
    let mode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? NSNumber
    #expect(mode?.intValue == 0o600)
    let json = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any]
    #expect(json?["version"] as? Int == 1)
    let entries = json?["entries"] as? [[String: Any]]
    #expect(entries?.first?["host_record"] as? String == home.id && entries?.first?["command"] as? String == "hostname")
    #expect(entries?.first?["cwd"] as? String == "" && (entries?.first?["added_ms"] as? NSNumber)?.uint64Value == 1_800_000_000_000)
    // Removing writes it again, with the same mode, and no leftover file.
    try list.remove(hostRecord: home.id, command: "hostname", cwd: "")
    #expect((try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? NSNumber)?.intValue == 0o600)
    #expect(try FileManager.default.contentsOfDirectory(atPath: file.deletingLastPathComponent().path) == ["device-allow.json"])
    // A file that does not parse, or of another version, throws and stays.
    try Data("{".utf8).write(to: file)
    #expect(throws: (any Error).self) { try DeviceAllowList(file: file) }
    try Data(#"{"version":2,"entries":[]}"#.utf8).write(to: file)
    #expect(throws: (any Error).self) { try DeviceAllowList(file: file) }
    #expect(try Data(contentsOf: file) == Data(#"{"version":2,"entries":[]}"#.utf8))
}
