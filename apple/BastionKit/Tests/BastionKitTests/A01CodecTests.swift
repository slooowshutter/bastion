import Foundation
import Testing

@testable import BastionKit

// Acceptance tests of card A1: the frame codec, records, positions and IDs
// in Swift. CONTRACTS.md sections 2, 3 and 6.1 (rule 4).

@Test func a01_goldenFramesDecodeAndEncodeAgain() throws {
    let entries = try manifest()
    #expect(entries.count >= 34)
    for entry in entries {
        let bytes = try golden(entry.file)
        let again: Data
        switch try FrameCodec.decode(bytes) {
        case .message(let body):
            #expect(entry.kind == "message", "\(entry.file)")
            #expect(body == bytes.dropFirst(), "\(entry.file): body")
            again = try FrameCodec.encodeMessage(body)
        case .terminal(let header, let payload):
            #expect(entry.kind == "terminal", "\(entry.file)")
            #expect(header.flags == entry.flags, "\(entry.file): flags")
            #expect(header.stream == entry.stream, "\(entry.file): stream")
            #expect(header.epoch == entry.epoch, "\(entry.file): epoch")
            #expect(String(header.offset) == entry.offset, "\(entry.file): offset")
            #expect(payload.count == entry.payload_len, "\(entry.file): payload length")
            #expect(payload == bytes.dropFirst(16), "\(entry.file): payload")
            again = try FrameCodec.encodeTerminal(header, payload: payload)
        }
        #expect(again == bytes, "\(entry.file): the encoder wrote other bytes")
    }
}

@Test func a01_goldenMessagesSurviveATypedRoundTrip() throws {
    for entry in try manifest() where entry.kind == "message" {
        let bytes = try golden(entry.file)
        if entry.direction == "host" {
            guard case .message(let message) = try FrameCodec.decodeFromHost(bytes) else {
                Issue.record("\(entry.file): not a message")
                continue
            }
            #expect(try FrameCodec.encode(message) == bytes, "\(entry.file): Swift wrote other bytes than protoc")
        } else {
            guard case .message(let message) = try FrameCodec.decodeFromClient(bytes) else {
                Issue.record("\(entry.file): not a message")
                continue
            }
            #expect(try FrameCodec.encode(message) == bytes, "\(entry.file): Swift wrote other bytes than protoc")
        }
    }
}

@Test func a01_decodedValuesAreTheGoldenValues() throws {
    guard case .message(let welcomeMessage) = try FrameCodec.decodeFromHost(try golden("host_welcome.bin")),
        case .welcome(let welcome)? = welcomeMessage.body
    else {
        Issue.record("host_welcome.bin is not welcome")
        return
    }
    #expect(welcome.hostName == "Home Mac")
    #expect(welcome.limits.maxMessageBytes == 1_048_576)
    #expect(welcome.limits.resumeWindowBytes == 33_554_432)

    guard case .message(let resetMessage) = try FrameCodec.decodeFromHost(try golden("host_resume_reset_host.bin")),
        case .resumeReset(let reset)? = resetMessage.body, case .host(let host)? = reset.state
    else {
        Issue.record("host_resume_reset_host.bin is not a host reset")
        return
    }
    #expect(host.seq == 41)
    #expect(host.snapshot.terminals.count == 4)
    #expect(host.snapshot.terminals[2].exit.signal == "SIGKILL")
}

@Test func a01_terminalFramesHaveADirection() throws {
    let input = try golden("term_input.bin")
    let output = try golden("term_output.bin")
    let snapshot = try golden("term_snapshot.bin")

    guard case .output(let header, let payload) = try FrameCodec.decodeFromHost(output) else {
        Issue.record("term_output.bin is not output")
        return
    }
    #expect(header == TerminalHeader(flags: 0, stream: 7, epoch: 3, offset: 44_000_000))
    #expect(payload == Data("\u{1b}[1;32mok\u{1b}[0m\r\n$ ".utf8))

    guard case .output(let snapshotHeader, _) = try FrameCodec.decodeFromHost(snapshot) else {
        Issue.record("term_snapshot.bin is not output")
        return
    }
    #expect(snapshotHeader.flags & FrameCodec.flagSnapshot != 0)

    guard case .input(let inputHeader, let inputPayload) = try FrameCodec.decodeFromClient(input) else {
        Issue.record("term_input.bin is not input")
        return
    }
    #expect(inputHeader == TerminalHeader(flags: FrameCodec.flagInput, stream: 7, epoch: 3, offset: 0))
    #expect(inputPayload == Data("ls -la\r".utf8))

    #expect(throws: FrameError.wrongDirection) { try FrameCodec.decodeFromHost(input) }
    #expect(throws: FrameError.wrongDirection) { try FrameCodec.decodeFromClient(output) }
    #expect(throws: FrameError.wrongDirection) { try FrameCodec.decodeFromClient(snapshot) }
}

@Test func a01_headerLayoutIsLittleEndian() throws {
    let header = TerminalHeader(flags: FrameCodec.flagSnapshot, stream: 0x1234, epoch: 0x0506_0708, offset: 0x1112_1314_1516_1718)
    let frame = try FrameCodec.encodeTerminal(header, payload: Data([0x7a]))
    #expect(Array(frame) == [0x02, 0x02, 0x34, 0x12, 0x08, 0x07, 0x06, 0x05, 0x18, 0x17, 0x16, 0x15, 0x14, 0x13, 0x12, 0x11, 0x7a])
}

@Test func a01_unknownFlagBitsAreKept() throws {
    guard case .terminal(let header, let payload) = try FrameCodec.decode(try golden("term_unknown_flag.bin")) else {
        Issue.record("not a terminal frame")
        return
    }
    #expect(header.flags == 0x84)
    #expect(payload == Data([0x78]))
}

@Test func a01_decodeWorksOnASliceOfData() throws {
    // A frame that sits in the middle of a larger buffer: its indices do not start at 0.
    let frame = try golden("term_input.bin")
    let buffer = Data([9, 9, 9]) + frame + Data([8, 8])
    let slice = buffer[3..<(3 + frame.count)]
    guard case .terminal(let header, let payload) = try FrameCodec.decode(slice) else {
        Issue.record("not a terminal frame")
        return
    }
    #expect(header.stream == 7)
    #expect(Data(payload) == Data("ls -la\r".utf8))
}

@Test func a01_decodeErrors() throws {
    #expect(throws: FrameError.empty) { try FrameCodec.decode(Data()) }
    #expect(throws: FrameError.unknownKind(0)) { try FrameCodec.decode(Data([0])) }
    #expect(throws: FrameError.unknownKind(3)) { try FrameCodec.decode(Data([3, 1, 2])) }
    #expect(try FrameCodec.decode(Data([1])) == .message(Data()))
    #expect(throws: FrameError.tooShort) { try FrameCodec.decode(Data(repeating: 2, count: 15)) }
    #expect(throws: FrameError.tooShort) { try FrameCodec.decode(Data([2])) }
    #expect(throws: FrameError.emptyPayload) { try FrameCodec.decode(Data(repeating: 2, count: 16)) }
    #expect(throws: FrameError.noBody) { try FrameCodec.decodeFromHost(Data([1])) }
    #expect(throws: FrameError.noBody) { try FrameCodec.decodeFromClient(Data([1])) }
    #expect(throws: FrameError.self) { try FrameCodec.decodeFromHost(Data([1, 0xff, 0xff])) }
}

@Test func a01_limitsAtTheEdge() throws {
    var message = Data(repeating: 1, count: Limits.maxMessageFrame)
    _ = try FrameCodec.decode(message)
    message.append(0)
    #expect(throws: FrameError.tooLarge(length: Limits.maxMessageFrame + 1, max: Limits.maxMessageFrame)) { try FrameCodec.decode(message) }

    var terminal = Data(repeating: 0, count: Limits.maxTerminalFrame)
    terminal[0] = 2
    _ = try FrameCodec.decode(terminal)
    terminal.append(0)
    #expect(throws: FrameError.tooLarge(length: Limits.maxTerminalFrame + 1, max: Limits.maxTerminalFrame)) { try FrameCodec.decode(terminal) }

    let header = TerminalHeader(flags: 0, stream: 1, epoch: 1, offset: 0)
    #expect(throws: FrameError.emptyPayload) { try FrameCodec.encodeTerminal(header, payload: Data()) }
    #expect(throws: FrameError.tooLarge(length: Limits.maxTerminalFrame + 1, max: Limits.maxTerminalFrame)) {
        try FrameCodec.encodeTerminal(header, payload: Data(repeating: 0, count: Limits.maxTerminalPayload + 1))
    }
    #expect(try FrameCodec.encodeTerminal(header, payload: Data(repeating: 0, count: Limits.maxTerminalPayload)).count == Limits.maxTerminalFrame)
    #expect(throws: FrameError.tooLarge(length: Limits.maxMessageFrame + 1, max: Limits.maxMessageFrame)) {
        try FrameCodec.encodeMessage(Data(repeating: 0, count: Limits.maxMessageFrame))
    }
}

@Test func a01_anUnknownFieldIsKept() throws {
    // HostMessage { reject { code: 77, message: "x", <field 99 varint 5> }, <field 2000 bytes "zz"> }
    let reject: [UInt8] = [0x08, 77, 0x12, 0x01, 0x78, 0x98, 0x06, 0x05]
    let frame = Data([0x01, 0x12, UInt8(reject.count)] + reject + [0x82, 0x7d, 0x02, 0x7a, 0x7a])
    guard case .message(let message) = try FrameCodec.decodeFromHost(frame), case .reject(let decoded)? = message.body else {
        Issue.record("not reject")
        return
    }
    #expect(decoded.code == .UNRECOGNIZED(77), "an unknown enum number is kept")
    #expect(decoded.message == "x")
    #expect(try FrameCodec.encode(message) == frame, "the unknown fields are written again")
}

@Test func a01_recordsRoundTripAtEverySplit() throws {
    let frames = [try golden("client_ping.bin"), try golden("term_input.bin"), try golden("host_welcome.bin"), Data([1])]
    var stream = Data()
    for frame in frames {
        stream.append(try RecordCodec.encode(frame))
    }
    #expect(Array(stream.prefix(4)) == [UInt8(frames[0].count), 0, 0, 0], "the prefix is a u32, little-endian")

    // One byte at a time, as a socket can give them.
    var decoder = RecordDecoder()
    var seen: [Data] = []
    for byte in stream {
        decoder.append(Data([byte]))
        while let frame = try decoder.next() {
            seen.append(Data(frame))
        }
    }
    #expect(seen == frames)

    // All at once.
    var whole = RecordDecoder()
    whole.append(stream)
    var count = 0
    while try whole.next() != nil { count += 1 }
    #expect(count == frames.count)
}

@Test func a01_recordErrors() throws {
    #expect(throws: FrameError.empty) { try RecordCodec.encode(Data()) }
    #expect(throws: FrameError.tooLarge(length: Limits.maxMessageFrame + 1, max: Limits.maxMessageFrame)) {
        try RecordCodec.encode(Data(repeating: 0, count: Limits.maxMessageFrame + 1))
    }

    var zero = RecordDecoder()
    zero.append(Data([0, 0, 0, 0]))
    #expect(throws: FrameError.empty) { try zero.next() }

    var over = RecordDecoder()
    withUnsafeBytes(of: UInt32(Limits.maxMessageFrame + 1).littleEndian) { over.append(Data($0)) }
    #expect(throws: FrameError.tooLarge(length: Limits.maxMessageFrame + 1, max: Limits.maxMessageFrame)) { try over.next() }

    var partial = RecordDecoder()
    partial.append(Data([5, 0, 0]))
    #expect(try partial.next() == nil)
    partial.append(Data([0, 1, 2, 3, 4]))
    #expect(try partial.next() == nil, "4 of 5 bytes")
    partial.append(Data([5]))
    #expect(try partial.next() == Data([1, 2, 3, 4, 5]))
}

@Test func a01_cursorRules() {
    func header(_ epoch: UInt32, _ offset: UInt64) -> TerminalHeader {
        TerminalHeader(flags: 0, stream: 1, epoch: epoch, offset: offset)
    }
    var cursor = TermCursor(epoch: 2, offset: 100)
    #expect(cursor.accept(header(2, 100), payloadLength: 10) == .applied)
    #expect(cursor == TermCursor(epoch: 2, offset: 110))
    #expect(cursor.accept(header(2, 100), payloadLength: 10) == .duplicate)
    #expect(cursor.accept(header(2, 50), payloadLength: 60) == .duplicate, "a frame that ends exactly at the cursor")
    #expect(cursor.accept(header(2, 105), payloadLength: 10) == .gap, "a frame that overlaps the cursor")
    #expect(cursor.accept(header(2, 111), payloadLength: 10) == .gap, "a frame after a hole")
    #expect(cursor.accept(header(1, 110), payloadLength: 10) == .wrongEpoch)
    #expect(cursor.accept(header(3, 110), payloadLength: 10) == .wrongEpoch)
    #expect(cursor == TermCursor(epoch: 2, offset: 110), "only applied moves the cursor")

    var seq = SeqCursor(seq: 41)
    #expect(seq.accept(42) == .applied)
    #expect(seq.seq == 42)
    #expect(seq.accept(42) == .duplicate)
    #expect(seq.accept(7) == .duplicate)
    #expect(seq.accept(44) == .gap)
    #expect(seq.seq == 42)
    #expect(seq.accept(43) == .applied)
}

@Test func a01_idsAndStreamNames() {
    let id = BastionID.make()
    #expect(id.count == 36)
    #expect(BastionID.isValid(id))
    #expect(id == id.lowercased())
    #expect(Set((0..<1000).map { _ in BastionID.make() }).count == 1000)
    #expect(BastionID.isValid("3f8a2b1c-4d5e-4f60-8a7b-9c0d1e2f3a4b"))
    for bad in [
        "", "3F8A2B1C-4D5E-4F60-8A7B-9C0D1E2F3A4B", "3f8a2b1c4d5e4f608a7b9c0d1e2f3a4b", "3f8a2b1c-4d5e-1f60-8a7b-9c0d1e2f3a4b",
        "3f8a2b1c-4d5e-4f60-8a7b-9c0d1e2f3a4", "3f8a2b1c-4d5e-4f60-8a7b-9c0d1e2f3a4bb", "gf8a2b1c-4d5e-4f60-8a7b-9c0d1e2f3a4b",
    ] {
        #expect(!BastionID.isValid(bad), "\(bad) must not be valid")
    }

    let terminal = "3f8a2b1c-4d5e-4f60-8a7b-9c0d1e2f3a4b"
    #expect(StreamName("host") == .host)
    #expect(StreamName("term:\(terminal)") == .terminal(terminal))
    #expect(StreamName.host.name == "host")
    #expect(StreamName.terminal(terminal).name == "term:\(terminal)")
    for bad in ["", "Host", "host ", "term:", "term:abc", "term", "fs:x", "term:\(terminal):x"] {
        #expect(StreamName(bad) == nil, "\(bad) must not parse")
    }
}

@Test func a01_limitsAreTheContract() {
    #expect(Limits.headerLength == 16)
    #expect(Limits.maxTerminalFrame == 65_536)
    #expect(Limits.maxTerminalPayload == 65_520)
    #expect(Limits.maxMessageFrame == 1_048_576)
}

@Test func a01_aRecordOfExactlyTheLimitRoundTrips() throws {
    let frame = Data(repeating: 1, count: Limits.maxMessageFrame)
    let record = try RecordCodec.encode(frame)
    #expect(record.count == 4 + Limits.maxMessageFrame)
    var decoder = RecordDecoder()
    decoder.append(record.dropLast())
    #expect(try decoder.next() == nil, "one byte is missing")
    decoder.append(record.suffix(1))
    #expect(try decoder.next() == frame)
    #expect(try decoder.next() == nil)
}
