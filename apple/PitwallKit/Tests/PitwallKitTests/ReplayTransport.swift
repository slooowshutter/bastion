import Foundation

@testable import PitwallKit

// Card A712. The replay of the frozen session of protocol 1 (CONTRACTS-7.md
// 6.3) against PitwallKit of today. A `ReplayTransport` gives the client the
// recorded host frames of one connection, each after the client frame that
// came before it in the recording was matched: the same arm and the same
// stream after mapping, with the handles and command IDs that the live client
// chose. An ID that the host made stays as recorded; the client only echoes
// it. Terminal frames go through as recorded, only their stream handle is
// mapped.
//
// The replay also checks that the live client sent every recorded client frame
// of the connection, that nothing was sent that the recording does not have,
// and that it does not stop in the middle of the recording: the test reads
// `finished` and `closedEarly` afterwards.

/// One frame of `tests/fixtures/protocol/v1/session.jsonl`.
struct ReplayLine: Sendable {
    enum Direction: Sendable { case client, host }

    let n: Int
    let conn: Int
    let direction: Direction
    let frame: Data
}

/// A frozen file that cannot be read as the recording says.
enum ReplayError: Error, CustomStringConvertible {
    case badLine(String)
    case badFrame(String)

    var description: String {
        switch self {
        case .badLine(let text): return "the recording is wrong: \(text)"
        case .badFrame(let text): return "the recording is wrong: \(text)"
        }
    }
}

/// Reads the frozen session and names its IDs, by the rules of
/// `tests/fixtures/protocol/v1/README.md`.
enum ReplaySession {
    private struct RawLine: Decodable {
        let n: Int
        let conn: Int
        let dir: String
        let frame: String
    }

    static func lines(url: URL) throws -> [ReplayLine] {
        let text = try String(contentsOf: url, encoding: .utf8)
        var lines: [ReplayLine] = []
        for raw in text.split(separator: "\n", omittingEmptySubsequences: true) {
            let value = try JSONDecoder().decode(RawLine.self, from: Data(raw.utf8))
            guard let frame = Data(base64Encoded: value.frame) else {
                throw ReplayError.badLine("line \(value.n): the frame is not base64")
            }
            let direction: ReplayLine.Direction
            switch value.dir {
            case "client": direction = .client
            case "host": direction = .host
            default: throw ReplayError.badLine("line \(value.n): the direction \(value.dir) is neither client nor host")
            }
            lines.append(ReplayLine(n: value.n, conn: value.conn, direction: direction, frame: frame))
        }
        return lines
    }

    /// The lines of each connection, connections in rising order.
    static func byConnection(_ lines: [ReplayLine]) -> [[ReplayLine]] {
        Set(lines.map(\.conn)).sorted().map { conn in lines.filter { $0.conn == conn } }
    }

    /// `<id:N>` for every ID, N in the order of its first use in a message
    /// frame of the session (both directions, both connections). The scan
    /// reads the whole frame, kind byte included, and moves by 36 bytes at
    /// each ID and by one byte anywhere else.
    static func nameMap(_ lines: [ReplayLine]) -> [String: String] {
        var numbers: [String: Int] = [:]
        for line in lines where line.frame.first == FrameCodec.kindMessage {
            let bytes = [UInt8](line.frame)
            var at = 0
            while at + 36 <= bytes.count {
                let window = Array(bytes[at..<(at + 36)])
                if let id = String(bytes: window, encoding: .ascii), PitwallID.isValid(id) {
                    if numbers[id] == nil { numbers[id] = numbers.count + 1 }
                    at += 36
                } else {
                    at += 1
                }
            }
        }
        return numbers.mapValues { "<id:\($0)>" }
    }
}

/// The transport of one recorded connection. It waits for a client frame that
/// matches the next recorded client frame, then releases the host frames that
/// follow it in the recording.
actor ReplayTransport: Transport {
    private enum Step: Sendable {
        case client(PWClientMessage)
        case input(TerminalHeader, Data)
        case host(Data)
    }

    private let steps: [Step]
    /// The `n` of the recorded line of each step, for the report of a wait.
    private let numbers: [Int]
    /// A connection past the recording: it answers nothing and waits until it
    /// is closed. The run loop is held there until the test stops it.
    private let quiet: Bool
    private var index = 0
    private var pending: [Data] = []
    private var waiter: CheckedContinuation<Data?, Never>?
    private var ended = false
    /// A recorded handle to the handle that the live client chose.
    private var handleMap: [UInt16: UInt16] = [:]
    /// The live command IDs, in the order of the commands that were matched.
    private var commandQueue: [String] = []
    /// A recorded prompt ID to the live one.
    private var promptMap: [String: String] = [:]

    private(set) var sent: [Data] = []
    private(set) var mismatches: [String] = []
    private(set) var inputMatches = 0
    /// True once every recorded step of this connection was played.
    private(set) var finished = false
    /// True when the client closed this connection before the recording ended.
    private(set) var closedEarly = false

    init(lines: [ReplayLine]) throws {
        var steps: [Step] = []
        var numbers: [Int] = []
        for line in lines {
            switch line.direction {
            case .client:
                guard let decoded = try? FrameCodec.decodeFromClient(line.frame) else {
                    throw ReplayError.badFrame("frame \(line.n): the client frame does not decode")
                }
                switch decoded {
                case .message(let message): steps.append(.client(message))
                case .input(let header, let payload): steps.append(.input(header, Data(payload)))
                }
            case .host:
                steps.append(.host(line.frame))
            }
            numbers.append(line.n)
        }
        self.steps = steps
        self.numbers = numbers
        self.quiet = steps.isEmpty
    }

    func send(_ frame: Data) async throws {
        sent.append(frame)
        if quiet { return }
        guard let decoded = try? FrameCodec.decodeFromClient(frame) else {
            mismatches.append("a client frame that does not decode")
            return
        }
        let liveKey = clientKey(decoded)
        guard index < steps.count else {
            mismatches.append("the client sent \(liveKey) after the recording ended")
            return
        }
        switch steps[index] {
        case .client(let recorded):
            let recordedKey = clientKey(.message(recorded))
            guard recordedKey == liveKey else {
                mismatches.append("the recording waits for \(recordedKey) at line \(frameNumber(index)), the client sent \(liveKey)")
                return
            }
            match(recorded, decoded)
            index += 1
        case .input(let header, let payload):
            guard case .input(let liveHeader, let livePayload) = decoded else {
                mismatches.append("the recording waits for an input at line \(frameNumber(index)), the client sent \(liveKey)")
                return
            }
            // The same arm (an input) and the same stream after mapping, with
            // the epoch and the payload of the recording.
            guard let mapped = handleMap[header.stream] else {
                mismatches.append("the input at line \(frameNumber(index)) is for handle \(header.stream), which the client never subscribed")
                return
            }
            guard liveHeader.stream == mapped else {
                mismatches.append("the input at line \(frameNumber(index)) is for handle \(header.stream), the client used \(liveHeader.stream)")
                return
            }
            guard liveHeader.epoch == header.epoch else {
                mismatches.append("the input at line \(frameNumber(index)) is for epoch \(header.epoch), the client used \(liveHeader.epoch)")
                return
            }
            guard Data(livePayload) == payload else {
                mismatches.append(
                    "the input at line \(frameNumber(index)) differs: the recording has \(payload.count) bytes, the client \(livePayload.count)")
                return
            }
            inputMatches += 1
            index += 1
        case .host:
            mismatches.append("the transport is at host frame \(index) that was not flushed")
            return
        }
        flush()
    }

    func receive() async throws -> Data? {
        if !pending.isEmpty { return pending.removeFirst() }
        if ended { return nil }
        return await withCheckedContinuation { (continuation: CheckedContinuation<Data?, Never>) in
            waiter = continuation
        }
    }

    func close() async {
        if !finished { closedEarly = true }
        ended = true
        if let waiter {
            self.waiter = nil
            waiter.resume(returning: nil)
        }
    }

    /// What the connection did not reach, for the test's report. `nil` when it
    /// played the whole recording.
    func unfinishedText() -> String? {
        guard !finished else { return nil }
        return "the client never sent the frame of line \(frameNumber(index)) (\(stepKey))"
    }

    /// The number of the recorded line of the step where the client stopped.
    private func frameNumber(_ at: Int) -> Int {
        at < numbers.count ? numbers[at] : (numbers.last ?? -1)
    }

    /// The key of the step where the client stopped.
    var stepKey: String {
        guard index < steps.count else { return "the end" }
        switch steps[index] {
        case .client(let message): return clientKey(.message(message))
        case .input: return "input"
        case .host: return "a host frame"
        }
    }

    // MARK: - Matching and mapping

    private func match(_ recorded: PWClientMessage, _ live: ClientFrame) {
        guard case .message(let liveMessage) = live, let recordedBody = recorded.body, let liveBody = liveMessage.body else { return }
        switch recordedBody {
        case .hello:
            guard case .hello(let liveHello) = liveBody else { return }
            // The client of today says protocol 2 with a min of 1. The
            // recorded welcome answers with protocol 1; the client must stay
            // there and send nothing that is new in 2.
            if liveHello.protocol != Limits.protocolVersion {
                mismatches.append("the client hello says protocol \(liveHello.protocol), the fix is \(Limits.protocolVersion)")
            }
            if liveHello.protocolMin != Limits.protocolVersionMin {
                mismatches.append("the client hello says protocol_min \(liveHello.protocolMin), the fix is \(Limits.protocolVersionMin)")
            }
            if !liveHello.clientNonce.isEmpty {
                mismatches.append("a token hello is not keyed, but client_nonce is set")
            }
        case .subscribe(let recordedSubscribe):
            guard case .subscribe(let liveSubscribe) = liveBody else { return }
            handleMap[UInt16(recordedSubscribe.handle)] = UInt16(liveSubscribe.handle)
            // The resume of connection 2 is matched by its stream and by the
            // position that the client asks with: it must be the position that
            // the client saw on connection 1 (CONTRACTS-7.md 6.3).
            if recordedSubscribe.hasPosition != liveSubscribe.hasPosition {
                mismatches.append(
                    "the client subscribed \(recordedSubscribe.stream) "
                        + "\(liveSubscribe.hasPosition ? "with" : "without") a position, the recording has one: \(recordedSubscribe.hasPosition)")
            } else if recordedSubscribe.hasPosition,
                recordedSubscribe.position.epoch != liveSubscribe.position.epoch || recordedSubscribe.position.at != liveSubscribe.position.at
            {
                mismatches.append(
                    "the client resumed \(recordedSubscribe.stream) at (epoch \(liveSubscribe.position.epoch), \(liveSubscribe.position.at)), "
                        + "the recording at (epoch \(recordedSubscribe.position.epoch), \(recordedSubscribe.position.at))")
            }
        case .command(let recordedCommand):
            if case .command(let liveCommand) = liveBody {
                commandQueue.append(liveCommand.commandID)
                if case .sendPrompt(let recordedSend) = recordedCommand.body, case .sendPrompt(let liveSend) = liveCommand.body {
                    promptMap[recordedSend.promptID] = liveSend.promptID
                }
            }
        default:
            break
        }
    }

    private func flush() {
        while index < steps.count {
            guard case .host(let data) = steps[index] else { break }
            index += 1
            guard let mapped = mapHost(data) else { return }
            pending.append(mapped)
        }
        if let waiter, !pending.isEmpty {
            self.waiter = nil
            waiter.resume(returning: pending.removeFirst())
        }
        if index >= steps.count {
            finished = true
            ended = true
            if pending.isEmpty, let waiter {
                self.waiter = nil
                waiter.resume(returning: nil)
            }
        }
    }

    /// A recorded host frame with the handles and command IDs of the live run.
    /// `nil` and a mismatch when it cannot be mapped: the replay never goes on
    /// with a frame that the client did not ask for.
    private func mapHost(_ data: Data) -> Data? {
        guard let decoded = try? FrameCodec.decodeFromHost(data) else {
            mismatches.append("a recorded host frame does not decode")
            return nil
        }
        switch decoded {
        case .output(let header, let payload):
            guard let stream = handleMap[header.stream] else {
                mismatches.append("the output for handle \(header.stream) has no live handle")
                return nil
            }
            var mapped = header
            mapped.stream = stream
            guard let frame = try? FrameCodec.encodeTerminal(mapped, payload: payload) else {
                mismatches.append("the output frame does not encode")
                return nil
            }
            return frame
        case .message(var message):
            guard let body = message.body else { return data }
            switch body {
            case .resumeReset:
                guard let handle = liveUInt32(message.resumeReset.handle, "resume_reset") else { return nil }
                message.resumeReset.handle = handle
            case .resumeCurrent:
                guard let handle = liveUInt32(message.resumeCurrent.handle, "resume_current") else { return nil }
                message.resumeCurrent.handle = handle
            case .resumeDelta:
                guard let handle = liveUInt32(message.resumeDelta.handle, "resume_delta") else { return nil }
                message.resumeDelta.handle = handle
            case .hostEvent:
                guard let handle = liveUInt32(message.hostEvent.handle, "host_event") else { return nil }
                message.hostEvent.handle = handle
            case .sessionEvent:
                guard let handle = liveUInt32(message.sessionEvent.handle, "session_event") else { return nil }
                message.sessionEvent.handle = handle
            case .streamError:
                guard let handle = liveUInt32(message.streamError.handle, "stream_error") else { return nil }
                message.streamError.handle = handle
            case .commandResult:
                guard !commandQueue.isEmpty else {
                    mismatches.append("a command result came with no command before it")
                    return nil
                }
                message.commandResult.commandID = commandQueue.removeFirst()
                if case .prompt(var status)? = message.commandResult.result, let mapped = promptMap[status.promptID] {
                    status.promptID = mapped
                    message.commandResult.result = .prompt(status)
                }
            default:
                break
            }
            guard let frame = try? FrameCodec.encode(message) else {
                mismatches.append("the host message does not encode")
                return nil
            }
            return frame
        }
    }

    private func liveUInt32(_ recorded: UInt32, _ what: String) -> UInt32? {
        guard let live = handleMap[UInt16(truncatingIfNeeded: recorded)] else {
            mismatches.append("\(what): the recorded handle \(recorded) has no live handle")
            return nil
        }
        return UInt32(live)
    }

    private func clientKey(_ frame: ClientFrame) -> String {
        switch frame {
        case .input:
            return "input"
        case .message(let message):
            guard let body = message.body else { return "none" }
            switch body {
            case .hello: return "hello"
            case .ping: return "ping"
            case .subscribe(let subscribe): return "subscribe:\(subscribe.stream)"
            case .unsubscribe(let unsubscribe): return "unsubscribe:\(unsubscribe.handle)"
            case .command(let command): return "command:\(commandArm(command.body))"
            default: return "other"
            }
        }
    }

    /// The name of a oneof arm, for example `openTerminal`. The live and the
    /// recorded frame are the same command when their arms are the same; the
    /// arguments (a workspace ID, a size) may differ and are not compared.
    private func commandArm(_ body: PWCommand.OneOf_Body?) -> String {
        guard let body else { return "none" }
        return Mirror(reflecting: body).children.first?.label ?? "?"
    }
}

/// Dials each recorded connection in turn, then a quiet one, and keeps every
/// frame that the client sent.
actor ReplayDialer: TransportDialer {
    private let connections: [[ReplayLine]]
    private var made: [ReplayTransport] = []
    private(set) var dials = 0
    /// The number of recorded connections of the session.
    nonisolated let connectionCount: Int

    init(connections: [[ReplayLine]]) {
        self.connections = connections
        self.connectionCount = connections.count
    }

    func dial() async throws -> any Transport {
        dials += 1
        let lines = dials <= connections.count ? connections[dials - 1] : []
        let transport = try ReplayTransport(lines: lines)
        made.append(transport)
        return transport
    }

    /// The frames that the client sent, one list for each connection that was
    /// dialed (the recorded ones first, then the quiet ones).
    func clientFramesByConnection() async -> [[Data]] {
        var frames: [[Data]] = []
        for transport in made { frames.append(await transport.sent) }
        return frames
    }

    /// One entry for each recorded connection: whether the client played it to
    /// its end, whether it closed it early, and where it stopped.
    func connectionResults() async -> [(finished: Bool, early: Bool, note: String?)] {
        var results: [(Bool, Bool, String?)] = []
        for transport in made.prefix(connections.count) {
            results.append((await transport.finished, await transport.closedEarly, await transport.unfinishedText()))
        }
        return results
    }

    func allMismatches() async -> [String] {
        var found: [String] = []
        for transport in made { found += await transport.mismatches }
        return found
    }

    func inputMatchCount() async -> Int {
        var total = 0
        for transport in made { total += await transport.inputMatches }
        return total
    }
}
