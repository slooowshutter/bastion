import Foundation
import Testing

@testable import PitwallKit

// Review finding 14 (13 Nov): the count of the forwards was checked before
// the wait for the listener, so opens at the same time passed
// `Limits.forwardsMax`. A second open of one forward and a close during an
// open also left a listener that no forward held.

/// No host answers here: `open` only listens, and no TCP client connects.
private func target(port: UInt16, workspace: String) -> ForwardTarget {
    ForwardTarget(socketURL: URL(string: "ws://127.0.0.1:9/v1/socket")!, deviceID: "d", token: "t", workspaceID: workspace, port: port)
}

private func loopback(_ port: UInt16) -> sockaddr_in {
    var address = sockaddr_in()
    address.sin_family = sa_family_t(AF_INET)
    address.sin_addr.s_addr = inet_addr("127.0.0.1")
    address.sin_port = port.bigEndian
    return address
}

/// A socket that holds `127.0.0.1:<port>`, as a program of this Mac that
/// listens there. `nil` when the port is taken already.
private func squat(_ port: UInt16) -> Int32? {
    let fd = socket(AF_INET, SOCK_STREAM, 0)
    var address = loopback(port)
    let bound = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
    guard bound == 0, listen(fd, 1) == 0 else {
        close(fd)
        return nil
    }
    return fd
}

/// True when nothing holds `127.0.0.1:<port>`: no listener of a forward is left there.
private func isFree(_ port: UInt16) -> Bool {
    guard let fd = squat(port) else { return false }
    close(fd)
    return true
}

/// A free port of 127.0.0.1 below the range of the system ports. The
/// system gives those to the TCP clients and to `freePort` of the other
/// tests, and a client or its TIME_WAIT holds its port: there a port can
/// stay taken after a forward closed, and a forward here could take the
/// port of another test.
private func quietPort() throws -> UInt16 {
    try #require((0..<1_000).lazy.map { _ in UInt16.random(in: 20_000..<40_000) }.first(where: isFree))
}

private func eventually(_ what: String, seconds: Double = 20, _ check: () async -> Bool) async {
    for _ in 0..<Int(seconds * 50) {
        if await check() { return }
        try? await Task.sleep(for: .milliseconds(20))
    }
    Issue.record("never happened: \(what)")
}

@Test(.timeLimit(.minutes(1))) func lead_concurrentOpensNeverPassTheForwardLimit() async throws {
    let forwarder = PortForwarder()
    var targets: [ForwardTarget] = []
    for index in 0...Limits.forwardsMax { targets.append(target(port: try quietPort(), workspace: "w\(index)")) }
    let answers = await withTaskGroup(of: Result<ForwardInfo, any Error>.self) { group in
        for one in targets {
            group.addTask {
                do { return .success(try await forwarder.open(one)) } catch { return .failure(error) }
            }
        }
        var answers: [Result<ForwardInfo, any Error>] = []
        for await answer in group { answers.append(answer) }
        return answers
    }
    let opened = answers.compactMap { try? $0.get() }
    let refused = answers.compactMap { if case .failure(let error) = $0 { error } else { nil } }
    #expect(opened.count == Limits.forwardsMax, "\(opened.count) forwards opened")
    #expect(refused.count == 1 && refused.first as? ForwardError == .tooManyForwards, "\(refused)")
    #expect(await forwarder.forwards.count == Limits.forwardsMax)
    await forwarder.closeAll()
    #expect(await forwarder.forwards.isEmpty)
}

@Test(.timeLimit(.minutes(1))) func lead_aSecondOpenOfAForwardOnItsWayOpensNothingMore() async throws {
    let forwarder = PortForwarder()
    let one = target(port: try quietPort(), workspace: "same")
    async let first = forwarder.open(one)
    async let second = forwarder.open(one)
    let (a, b) = try await (first, second)
    #expect(a == b, "two answers for one forward: \(a) and \(b)")
    #expect(await forwarder.forwards == [a])
    await forwarder.close(workspaceID: one.workspaceID, port: one.port)
    #expect(await forwarder.forwards.isEmpty)
    for port in Set([a.localPort, b.localPort]) {
        await eventually("nothing listens on \(port) after the close") { isFree(port) }
    }
}

@Test(.timeLimit(.minutes(1))) func lead_closeWhileAnOpenIsOnItsWayLeavesNoListener() async throws {
    let forwarder = PortForwarder()
    for index in 1..<Limits.forwardsMax {
        _ = try await forwarder.open(target(port: try quietPort(), workspace: "w\(index)"))
    }
    // Programs of this Mac hold a run of ports, so the open tries them one
    // by one and is on its way for a while.
    let base = try quietPort()
    let squatters = (0..<UInt16(200)).compactMap { squat(base + $0) }
    defer { for fd in squatters { close(fd) } }
    let after = try #require((base + 200..<base + 400).first(where: isFree))

    let opening = Task { try await forwarder.open(target(port: base, workspace: "on its way")) }
    // The open has its place when one more is refused. A bad host is
    // refused after the limit, and opens nothing.
    let probe = ForwardTarget(socketURL: URL(string: "http://127.0.0.1:9/v1/socket")!, deviceID: "d", token: "t", workspaceID: "probe", port: base)
    let deadline = ContinuousClock.now + .seconds(20)
    var placeTaken = false
    while !placeTaken, ContinuousClock.now < deadline {
        do { _ = try await forwarder.open(probe) } catch ForwardError.tooManyForwards { placeTaken = true } catch {}
        await Task.yield()
    }
    #expect(placeTaken, "the open on its way took no place under the limit")
    await forwarder.close(workspaceID: "on its way", port: base)

    switch await opening.result {
    case .success(let info): Issue.record("the open answered a forward that was closed while it opened: \(info)")
    case .failure(let error): #expect(error is CancellationError, "\(error)")
    }
    #expect(await forwarder.forwards.count == Limits.forwardsMax - 1)
    #expect(await !forwarder.forwards.contains { $0.workspaceID == "on its way" })
    await eventually("nothing listens above the held ports") { isFree(after) }
    // Its place is free again.
    _ = try await forwarder.open(target(port: try quietPort(), workspace: "after"))
    #expect(await forwarder.forwards.count == Limits.forwardsMax)
    await forwarder.closeAll()
}
