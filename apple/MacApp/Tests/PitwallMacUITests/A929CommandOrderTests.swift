import AppKit
import Foundation
import PitwallKit
import Testing

@testable import PitwallMacUI

// Tests of card A929: the commands of a chat leave for their host in the
// order they were given, each one without waiting for the answer of the
// one before (CONTRACTS.md 8.1: the host runs them in their order of
// arrival). The chat controller of a fixture window that is never shown
// is joined to hosts in memory (`A35Host`).

private let codexID = AgentSamples.codexChat.chatID

/// The request ID and the decision of an `answer_approval`.
private func a929Answer(_ command: PWCommand) -> (request: String, decision: PWApprovalOption)? {
    guard case .answerApproval(let answer)? = command.body else { return nil }
    return (answer.requestID, answer.decision)
}

private struct A929Dialer: TransportDialer {
    let host: A35Host
    let slowSend: @Sendable (PWCommand) -> Duration?

    func dial() async throws -> any Transport {
        A929Transport(host: host, link: await host.accept(), slowSend: slowSend)
    }
}

/// A transport to a host in memory that holds a command a while before
/// the host gets it, when `slowSend` gives a time for it.
private struct A929Transport: Transport {
    let host: A35Host
    let link: Int
    let slowSend: @Sendable (PWCommand) -> Duration?

    func send(_ frame: Data) async throws {
        if case .message(let message)? = try? FrameCodec.decodeFromClient(frame), case .command(let command)? = message.body,
            let wait = slowSend(command)
        {
            try await Task.sleep(for: wait)
        }
        try await host.received(link, frame)
    }

    func receive() async throws -> Data? { await host.next(link) }
    func close() async { await host.cut(link) }
}

/// A host in memory and a connection to it that is ready.
@MainActor
private final class A929Host {
    let host = A35Host()
    let connection: Connection
    private var reader: Task<Void, Never>?

    init(slowSend: @escaping @Sendable (PWCommand) -> Duration? = { _ in nil }) async throws {
        connection = Connection(
            dialer: A929Dialer(host: host, slowSend: slowSend), credentials: Credentials(deviceID: "device", token: "token", build: "test"),
            timing: ConnectionTiming(pingInterval: 30, handshakeTimeout: 5, probeTimeout: 0.2, reconnectDelays: [0]))
        var ready = false
        let connection = connection
        reader = Task { @MainActor in
            for await event in connection.events {
                if case .state(.ready) = event { ready = true }
            }
        }
        await connection.start()
        try await a35Until("the connection is ready") { ready }
    }

    /// The request IDs of the `answer_approval` that the host got, in order.
    func requests() async -> [String] {
        await host.commands.compactMap { a929Answer($0)?.request }
    }

    func stop() async {
        await host.release()
        await connection.stop()
        reader?.cancel()
    }
}

// MARK: - Return then Escape

@MainActor @Test func a929_allowThenDenyLeaveInTheirOrderAHundredTimesInARow() async throws {
    let window = try FixtureDock.chat(agents: true)
    let nsWindow = try #require(window.dock.window)
    // The first send of each pair is the slow one: the "allow" waits in the
    // transport, and the host holds its answer until the round ends.
    let isAllow: @Sendable (PWCommand) -> Bool = { a929Answer($0)?.decision == .allowOnce }
    let host = try await A929Host(slowSend: { isAllow($0) ? .milliseconds(2) : nil })
    await host.host.hold(isAllow)
    window.connect(host.connection)
    window.chat.send(ChatTabsAction.select(codexID))
    window.root.layoutSubtreeIfNeeded()
    func key(_ code: UInt16, _ characters: String) throws -> NSEvent {
        try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: nsWindow.windowNumber, context: nil,
                characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code))
    }
    func answers() async -> [String] {
        await host.host.commands.compactMap { command in a929Answer(command).map { "\($0.request) \($0.decision)" } }
    }
    do {
        for round in 1...100 {
            // Return then Escape at once, as two quick keys of the owner.
            #expect(window.chat.handleKey(try key(36, "\r")))
            #expect(window.chat.handleKey(try key(53, "\u{1B}")))
            // The deny arrives while the answer of the allow is held: a slow
            // answer does not hold the next send.
            try await a35Until("the two answers of round \(round)") { await answers().count == 2 * round }
            let pair = await Array(answers().suffix(2))
            guard pair == ["0:2 allowOnce", "0:2 deny"] else {
                Issue.record("round \(round): \(pair)")
                break
            }
            await host.host.release()
            await host.host.hold(isAllow)
        }
    } catch {
        await host.stop()
        throw error
    }
    await host.stop()
}

// MARK: - Ten at once

@MainActor @Test func a929_tenCommandsLeaveInTheirOrderAndAFailureHoldsNone() async throws {
    let window = try FixtureDock.chat()
    let host = try await A929Host()
    // The host answers the third of each round with an error.
    await host.host.set { command in
        guard a929Answer(command)?.request.hasSuffix(".2") == true else { return nil }
        return a35Error(.failedPrecondition, "the request is gone")
    }
    var notices: [String] = []
    window.chat.notice = { notices.append($0) }
    window.chat.connection = { $0 == "h1" ? host.connection : nil }
    do {
        // Ten rounds: one round in order could be luck.
        for round in 1...10 {
            for index in 0..<10 {
                window.chat.command("Answer \(index)", onHost: "h1") {
                    try await $0.answerApproval("r\(round).\(index)", in: "c1", decision: .deny)
                }
            }
            try await a35Until("the ten commands of round \(round)") { await host.requests().count == 10 * round }
            #expect(await Array(host.requests().suffix(10)) == (0..<10).map { "r\(round).\($0)" })
            try await a35Until("the error of the third of round \(round)") { notices.count == round }
            #expect(notices.last == "Answer 2: the request is gone")
        }
        #expect(notices.count == 10)
    } catch {
        await host.stop()
        throw error
    }
    await host.stop()
}

/// A command that fails before it leaves (its frame is too large) does
/// not hold the ones given after it either.
@MainActor @Test func a929_aCommandThatCannotLeaveHoldsNone() async throws {
    let window = try FixtureDock.chat()
    let host = try await A929Host()
    var notices: [String] = []
    window.chat.notice = { notices.append($0) }
    window.chat.connection = { _ in host.connection }
    let tooLarge = String(repeating: "x", count: Limits.maxMessageFrame)
    do {
        for index in 0..<10 {
            let message = index == 2 ? tooLarge : ""
            window.chat.command("Answer \(index)", onHost: "h1") {
                try await $0.answerApproval("r\(index)", in: "c1", decision: .deny, message: message)
            }
        }
        try await a35Until("the nine commands that can leave") { await host.requests().count == 9 }
        #expect(await host.requests() == (0..<10).filter { $0 != 2 }.map { "r\($0)" })
        try await a35Until("the error of the third") { !notices.isEmpty }
        #expect(notices.count == 1)
        #expect(notices.first?.hasPrefix("Answer 2: ") == true)
    } catch {
        await host.stop()
        throw error
    }
    await host.stop()
}

// MARK: - Two hosts

@MainActor @Test func a929_aSlowHostHoldsNoCommandOfAnother() async throws {
    let window = try FixtureDock.chat()
    // The slow host: each send takes a while, and it answers nothing until
    // the test lets it.
    let slow = try await A929Host(slowSend: { _ in .milliseconds(50) })
    await slow.host.hold { _ in true }
    let fast = try await A929Host()
    let connections = ["slow": slow.connection, "fast": fast.connection]
    window.chat.connection = { connections[$0] }
    let answered = Shared<[String]>([])
    do {
        for index in 0..<3 {
            for name in ["slow", "fast"] {
                window.chat.command("Answer \(name) \(index)", onHost: name) {
                    try await $0.answerApproval("\(name)-\(index)", in: "c1", decision: .deny)
                    answered.change { $0.append("\(name)-\(index)") }
                }
            }
        }
        try await a35Until("the answers of the fast host") { answered.value.count == 3 }
        #expect(Set(answered.value) == ["fast-0", "fast-1", "fast-2"])
        #expect(await fast.requests() == ["fast-0", "fast-1", "fast-2"])
        await slow.host.release()
        try await a35Until("the answers of the slow host") { answered.value.count == 6 }
        #expect(await slow.requests() == ["slow-0", "slow-1", "slow-2"])
    } catch {
        await slow.stop()
        await fast.stop()
        throw error
    }
    await slow.stop()
    await fast.stop()
}
