import Foundation
import Testing

@testable import PitwallKit

// Acceptance tests of card A5: the state of the `host` stream and its
// reducer. CONTRACTS.md sections 6.3 and 6.4. A5 needs A1: these tests read
// frames with the codec of A1.

private let t1 = "3f8a2b1c-4d5e-4f60-8a7b-9c0d1e2f3a4b"
private let t2 = "5a6b7c8d-9e0f-4a1b-8c2d-3e4f5a6b7c8d"
private let t3 = "6b7c8d9e-0f1a-4b2c-9d3e-4f5a6b7c8d9e"

/// The frames of `tests/fixtures/app/host-stream.records`, in order.
/// `scripts/gen-host-stream-fixture.py` lists what each one is.
private func recordedMessages() throws -> [PWHostMessage] {
    let data = try Data(contentsOf: repoRoot.appendingPathComponent("tests/fixtures/app/host-stream.records"))
    var decoder = RecordDecoder()
    decoder.append(data)
    var messages: [PWHostMessage] = []
    while let frame = try decoder.next() {
        guard case .message(let message) = try FrameCodec.decodeFromHost(frame) else {
            Issue.record("a frame of the recording is not a message")
            continue
        }
        messages.append(message)
    }
    return messages
}

private func info(_ id: String, title: String = "t", created: UInt64, state: PWTerminalState = .running) -> PWTerminalInfo {
    var info = PWTerminalInfo()
    info.terminalID = id
    info.title = title
    info.folder = "~/code"
    info.state = state
    info.epoch = 1
    info.cols = 100
    info.rows = 30
    info.createdMs = created
    return info
}

private func reset(seq: UInt64, epoch: UInt32, _ terminals: [PWTerminalInfo]) -> PWHostMessage {
    var message = PWHostMessage()
    message.resumeReset.epoch = epoch
    message.resumeReset.host.seq = seq
    message.resumeReset.host.snapshot.terminals = terminals
    return message
}

private func upserted(seq: UInt64, _ terminal: PWTerminalInfo) -> PWHostMessage {
    var message = PWHostMessage()
    message.hostEvent.seq = seq
    message.hostEvent.terminalUpserted = terminal
    return message
}

private func removed(seq: UInt64, _ id: String) -> PWHostMessage {
    var message = PWHostMessage()
    message.hostEvent.seq = seq
    message.hostEvent.terminalRemoved.terminalID = id
    return message
}

@Test func a05_replayOfRecordedFrames() throws {
    let messages = try recordedMessages()
    #expect(messages.count == 8)
    var state = HostState()
    var effects: [HostEffect] = []
    var afterEach: [HostState] = []
    for message in messages {
        effects.append(HostStore.reduce(&state, message))
        afterEach.append(state)
    }
    #expect(effects == [.none, .none, .none, .none, .none, .none, .none, .subscribeAgain])

    // 1. The snapshot.
    #expect(afterEach[0].epoch == 4)
    #expect(afterEach[0].seq == 10)
    #expect(afterEach[0].terminals.map(\.id) == [t1, t2])
    // 2. A new terminal sorts by its creation time.
    #expect(afterEach[1].terminals.map(\.id) == [t1, t3, t2])
    #expect(afterEach[1].seq == 11)
    // 3. An exit.
    #expect(afterEach[2].terminals.first { $0.id == t2 }?.state == .exited(.code(1)))
    // 4. A duplicate changes nothing.
    #expect(afterEach[3] == afterEach[2])
    // 5. Another kind of message changes nothing.
    #expect(afterEach[4] == afterEach[2])
    // 6. A removal.
    #expect(afterEach[5].terminals.map(\.id) == [t3, t2])
    // 7. A new title.
    #expect(afterEach[6].terminals.first?.title == "vim notes.txt")
    #expect(afterEach[6].seq == 14)
    // 8. A gap changes nothing.
    #expect(afterEach[7] == afterEach[6])
}

@Test func a05_snapshotReplacesState() {
    var state = HostState()
    #expect(state.epoch == nil)
    #expect(HostStore.reduce(&state, reset(seq: 7, epoch: 2, [info(t1, created: 5), info(t2, created: 6)])) == .none)
    #expect(HostStore.reduce(&state, upserted(seq: 8, info(t3, created: 7))) == .none)
    #expect(state.terminals.count == 3)

    // A new snapshot after a reconnect: a new epoch, a lower number, other terminals.
    #expect(HostStore.reduce(&state, reset(seq: 1, epoch: 3, [info(t3, title: "only", created: 7)])) == .none)
    #expect(state.epoch == 3)
    #expect(state.seq == 1)
    #expect(state.terminals.map(\.id) == [t3])
    #expect(state.terminals[0].title == "only")

    // An empty snapshot empties the list.
    #expect(HostStore.reduce(&state, reset(seq: 2, epoch: 3, [])) == .none)
    #expect(state.terminals.isEmpty)
}

@Test func a05_anEventBeforeTheFirstSnapshotAsksForOne() {
    var state = HostState()
    #expect(HostStore.reduce(&state, upserted(seq: 1, info(t1, created: 5))) == .subscribeAgain)
    #expect(state == HostState())
}

@Test func a05_theListKeepsTheOrderOfTheContract() {
    var state = HostState()
    // The snapshot arrives in the wrong order on purpose.
    _ = HostStore.reduce(&state, reset(seq: 1, epoch: 1, [info(t3, created: 30), info(t1, created: 10)]))
    #expect(state.terminals.map(\.id) == [t1, t3])
    // The same time: the ID decides.
    _ = HostStore.reduce(&state, upserted(seq: 2, info(t2, created: 30)))
    #expect(state.terminals.map(\.id) == [t1, t2, t3])
    // An update keeps the place.
    _ = HostStore.reduce(&state, upserted(seq: 3, info(t1, title: "new", created: 10)))
    #expect(state.terminals.map(\.id) == [t1, t2, t3])
    #expect(state.terminals[0].title == "new")
    // To remove a terminal that is not there is no error.
    #expect(HostStore.reduce(&state, removed(seq: 4, "7c8d9e0f-1a2b-4c3d-ae4f-5a6b7c8d9e0f")) == .none)
    #expect(state.terminals.count == 3)
    #expect(state.seq == 4)
}

@Test func a05_terminalRecordReadsEveryState() {
    var running = info(t1, created: 1, state: .running)
    running.restarts = 2
    let record = TerminalRecord(running)
    #expect(record == TerminalRecord(id: t1, title: "t", folder: "~/code", state: .running, epoch: 1, cols: 100, rows: 30, createdMs: 1, restarts: 2))

    #expect(TerminalRecord(info(t1, created: 1, state: .starting)).state == .starting)
    #expect(TerminalRecord(info(t1, created: 1, state: .unspecified)).state == .starting)
    #expect(TerminalRecord(info(t1, created: 1, state: .UNRECOGNIZED(42))).state == .starting, "a state of a newer host")

    var code = info(t1, created: 1, state: .exited)
    code.exit.code = 3
    #expect(TerminalRecord(code).state == .exited(.code(3)))
    var zero = info(t1, created: 1, state: .exited)
    zero.exit.code = 0
    #expect(TerminalRecord(zero).state == .exited(.code(0)), "exit code 0 is a code, not a missing value")
    var signal = info(t1, created: 1, state: .exited)
    signal.exit.signal = "SIGKILL"
    #expect(TerminalRecord(signal).state == .exited(.signal("SIGKILL")))
    var unknown = info(t1, created: 1, state: .exited)
    unknown.exit.unknown = true
    #expect(TerminalRecord(unknown).state == .exited(.unknown))
    #expect(TerminalRecord(info(t1, created: 1, state: .exited)).state == .exited(.unknown), "EXITED with no exit")
}

@Test func a05_reduceIsAPureFunction() throws {
    let messages = try recordedMessages()
    var one = HostState()
    var two = HostState()
    for message in messages { _ = HostStore.reduce(&one, message) }
    for message in messages { _ = HostStore.reduce(&two, message) }
    #expect(one == two)
}
