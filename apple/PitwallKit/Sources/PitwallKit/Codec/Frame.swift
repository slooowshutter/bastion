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
        notBuilt("A1")
    }

    /// Makes a message frame: the kind byte, then `body`. `tooLarge` when the
    /// frame would pass `Limits.maxMessageFrame`.
    public static func encodeMessage(_ body: Data) throws(FrameError) -> Data {
        notBuilt("A1")
    }

    /// Makes a terminal frame. `emptyPayload` for 0 bytes, `tooLarge` for
    /// more than `Limits.maxTerminalPayload` bytes.
    public static func encodeTerminal(_ header: TerminalHeader, payload: Data) throws(FrameError) -> Data {
        notBuilt("A1")
    }

    /// Makes the message frame of `message`.
    public static func encode(_ message: PWClientMessage) throws(FrameError) -> Data {
        notBuilt("A1")
    }

    /// Makes the message frame of `message`. For test servers.
    public static func encode(_ message: PWHostMessage) throws(FrameError) -> Data {
        notBuilt("A1")
    }

    /// Reads a frame that a host sent. An unknown protobuf field is kept. An
    /// unknown enum number is kept.
    public static func decodeFromHost(_ frame: Data) throws(FrameError) -> HostFrame {
        notBuilt("A1")
    }

    /// Reads a frame that a client sent. For test servers.
    public static func decodeFromClient(_ frame: Data) throws(FrameError) -> ClientFrame {
        notBuilt("A1")
    }
}
