import Foundation
import Testing

@testable import PitwallKit

// Extra tests of card A1. They cover what A01CodecTests.swift leaves open:
// random terminal frames that survive a round trip, and a record decoder that
// gets whole records and part of one in a single `append`.

@Test func a01_thousandRandomTerminalFramesRoundTrip() throws {
    var rng = SystemRandomNumberGenerator()
    for _ in 0..<1_000 {
        let flags = UInt8.random(in: 0...255, using: &rng)
        let stream = UInt16.random(in: 0...UInt16.max, using: &rng)
        let epoch = UInt32.random(in: 0...UInt32.max, using: &rng)
        let offset = UInt64.random(in: 0...UInt64.max, using: &rng)
        let length = Int.random(in: 1...4_096, using: &rng)
        var payload = Data(count: length)
        for i in 0..<length {
            payload[i] = UInt8.random(in: 0...255, using: &rng)
        }
        let header = TerminalHeader(flags: flags, stream: stream, epoch: epoch, offset: offset)
        let frame = try FrameCodec.encodeTerminal(header, payload: payload)
        guard case .terminal(let decodedHeader, let decodedPayload) = try FrameCodec.decode(frame) else {
            Issue.record("not a terminal frame")
            return
        }
        #expect(decodedHeader == header)
        #expect(Data(decodedPayload) == payload)
    }
}

@Test func a01_recordDecoderGetsTwoRecordsAndAHalfInOneAppend() throws {
    let first = try golden("client_ping.bin")
    let second = try golden("term_input.bin")
    let thirdFrame = try golden("host_welcome.bin")
    let third = try RecordCodec.encode(thirdFrame)
    let cut = third.count / 2
    let firstHalf = Data(third.prefix(cut))
    let secondHalf = Data(third.suffix(third.count - cut))

    var stream = try RecordCodec.encode(first)
    stream.append(try RecordCodec.encode(second))
    stream.append(firstHalf)

    var decoder = RecordDecoder()
    decoder.append(stream)
    #expect(try decoder.next() == first)
    #expect(try decoder.next() == second)
    #expect(try decoder.next() == nil, "the half record is not whole yet")

    decoder.append(secondHalf)
    #expect(try decoder.next() == thirdFrame)
    #expect(try decoder.next() == nil)
}

@Test func a01_recordDecoderWorksWhenItsBytesAreASlice() throws {
    let frame = try golden("term_input.bin")
    let buffer = Data([9, 9]) + frame + Data([8, 8])
    let slice = buffer[2..<(2 + frame.count)]
    var decoder = RecordDecoder()
    decoder.append(try RecordCodec.encode(Data(slice)))
    #expect(try decoder.next() == frame)
    #expect(try decoder.next() == nil)
}
