import Foundation

// Card A1. The frame codec. CONTRACTS.md section 2 is the contract, and the
// head of `engine/protocol/src/frame.rs` shows the same layout.
//
// The read path does not copy: a payload is a slice of the frame. A slice of
// `Data` keeps the indices of its base, so code uses `startIndex`, never 0.

/// The header of a terminal frame, without the kind byte.
public struct TerminalHeader: Equatable, Sendable {
    /// All 8 bits as they are on the wire. Unknown bits are kept.
    public var flags: UInt8
    public var stream: UInt16
    public var epoch: UInt32
    public var offset: UInt64

    public init(flags: UInt8, stream: UInt16, epoch: UInt32, offset: UInt64) {
        self.flags = flags
        self.stream = stream
        self.epoch = epoch
        self.offset = offset
    }
}

/// One decoded frame.
public enum Frame: Equatable, Sendable {
    /// The protobuf bytes, without the kind byte. Can be empty.
    case message(Data)
    case terminal(TerminalHeader, payload: Data)
}

/// What a client reads from a host.
public enum HostFrame: Equatable, Sendable {
    case message(PWHostMessage)
    /// A terminal frame without `flagInput`. `flagSnapshot` can be set.
    case output(TerminalHeader, payload: Data)
}

/// What a host reads from a client. The app needs it only for test servers.
public enum ClientFrame: Equatable, Sendable {
    case message(PWClientMessage)
    /// A terminal frame with `flagInput`.
    case input(TerminalHeader, payload: Data)
}

public enum FrameError: Error, Equatable, Sendable {
    case empty
    case unknownKind(UInt8)
    /// A terminal frame shorter than its header.
    case tooShort
    /// A terminal frame with no payload.
    case emptyPayload
    case tooLarge(length: Int, max: Int)
    /// The protobuf bytes do not parse. The text is the cause.
    case badProtobuf(String)
    /// The `body` oneof of the envelope is not set.
    case noBody
    /// An input frame at a client, or a frame with no `flagInput` at a host.
    case wrongDirection
}

public enum FrameCodec {
    public static let kindMessage: UInt8 = 0x01
    public static let kindTerminal: UInt8 = 0x02
    /// The payload is input, from a client to a host. `offset` is 0.
    public static let flagInput: UInt8 = 0x01
    /// The payload is a part of a snapshot.
    public static let flagSnapshot: UInt8 = 0x02

    /// Reads one frame. Errors, checked in this order: `empty`, `unknownKind`,
    /// then for a message frame `tooLarge`, and for a terminal frame
    /// `tooLarge`, `tooShort` (fewer than 16 bytes) and `emptyPayload`
    /// (exactly 16 bytes).
    public static func decode(_ frame: Data) throws(FrameError) -> Frame {
        guard !frame.isEmpty else { throw .empty }
        let base = frame.startIndex
        let kind = frame[base]
        switch kind {
        case kindMessage:
            guard frame.count <= Limits.maxMessageFrame else {
                throw .tooLarge(length: frame.count, max: Limits.maxMessageFrame)
            }
            return .message(frame.dropFirst())
        case kindTerminal:
            guard frame.count <= Limits.maxTerminalFrame else {
                throw .tooLarge(length: frame.count, max: Limits.maxTerminalFrame)
            }
            guard frame.count >= Limits.headerLength else { throw .tooShort }
            guard frame.count > Limits.headerLength else { throw .emptyPayload }
            let flags = frame[base + 1]
            let stream = readLE(frame, base + 2, 2, as: UInt16.self)
            let epoch = readLE(frame, base + 4, 4, as: UInt32.self)
            let offset = readLE(frame, base + 8, 8, as: UInt64.self)
            let header = TerminalHeader(flags: flags, stream: stream, epoch: epoch, offset: offset)
            return .terminal(header, payload: frame.dropFirst(Limits.headerLength))
        default:
            throw .unknownKind(kind)
        }
    }

    /// Makes a message frame: the kind byte, then `body`. `tooLarge` when the
    /// frame would pass `Limits.maxMessageFrame`.
    public static func encodeMessage(_ body: Data) throws(FrameError) -> Data {
        let length = 1 + body.count
        guard length <= Limits.maxMessageFrame else {
            throw .tooLarge(length: length, max: Limits.maxMessageFrame)
        }
        var out = Data(capacity: length)
        out.append(kindMessage)
        out.append(body)
        return out
    }

    /// Makes a terminal frame. `emptyPayload` for 0 bytes, `tooLarge` for
    /// more than `Limits.maxTerminalPayload` bytes.
    public static func encodeTerminal(_ header: TerminalHeader, payload: Data) throws(FrameError) -> Data {
        guard !payload.isEmpty else { throw .emptyPayload }
        let length = Limits.headerLength + payload.count
        guard length <= Limits.maxTerminalFrame else {
            throw .tooLarge(length: length, max: Limits.maxTerminalFrame)
        }
        var out = Data(capacity: length)
        out.append(kindTerminal)
        out.append(header.flags)
        appendLE(UInt64(header.stream), bytes: 2, to: &out)
        appendLE(UInt64(header.epoch), bytes: 4, to: &out)
        appendLE(header.offset, bytes: 8, to: &out)
        out.append(payload)
        return out
    }

    /// Makes the message frame of `message`.
    public static func encode(_ message: PWClientMessage) throws(FrameError) -> Data {
        let body: Data
        do {
            body = try message.serializedData()
        } catch {
            throw .badProtobuf(String(describing: error))
        }
        return try encodeMessage(body)
    }

    /// Makes the message frame of `message`. For test servers.
    public static func encode(_ message: PWHostMessage) throws(FrameError) -> Data {
        let body: Data
        do {
            body = try message.serializedData()
        } catch {
            throw .badProtobuf(String(describing: error))
        }
        return try encodeMessage(body)
    }

    /// Reads a frame that a host sent. An unknown protobuf field is kept. An
    /// unknown enum number is kept.
    public static func decodeFromHost(_ frame: Data) throws(FrameError) -> HostFrame {
        switch try decode(frame) {
        case .message(let body):
            let message: PWHostMessage
            do {
                message = try PWHostMessage(serializedBytes: body)
            } catch {
                throw .badProtobuf(String(describing: error))
            }
            guard message.body != nil else { throw .noBody }
            return .message(message)
        case .terminal(let header, let payload):
            guard header.flags & flagInput == 0 else { throw .wrongDirection }
            return .output(header, payload: payload)
        }
    }

    /// Reads a frame that a client sent. For test servers.
    public static func decodeFromClient(_ frame: Data) throws(FrameError) -> ClientFrame {
        switch try decode(frame) {
        case .message(let body):
            let message: PWClientMessage
            do {
                message = try PWClientMessage(serializedBytes: body)
            } catch {
                throw .badProtobuf(String(describing: error))
            }
            guard message.body != nil else { throw .noBody }
            return .message(message)
        case .terminal(let header, let payload):
            guard header.flags & flagInput != 0 else { throw .wrongDirection }
            return .input(header, payload: payload)
        }
    }

    /// Reads a little-endian unsigned integer of `count` bytes at `start`.
    /// Built with shifts, so no alignment is needed and a slice works.
    private static func readLE<T: FixedWidthInteger>(_ data: Data, _ start: Data.Index, _ count: Int, as type: T.Type) -> T {
        var value: T = 0
        for i in 0..<count {
            value |= T(data[start + i]) << (8 * i)
        }
        return value
    }

    /// Appends `value` as `bytes` little-endian bytes.
    private static func appendLE(_ value: UInt64, bytes: Int, to out: inout Data) {
        for i in 0..<bytes {
            out.append(UInt8(truncatingIfNeeded: value >> (8 * i)))
        }
    }
}
