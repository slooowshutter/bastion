import Foundation

// Card A1. Records on the local socket. CONTRACTS.md section 2.3: a u32
// little-endian length, then that many bytes of frame. The length is 1 to
// `Limits.maxMessageFrame`.

public enum RecordCodec {
    /// Makes one record: the length of `frame`, then `frame`. `empty` for 0
    /// bytes, `tooLarge` over `Limits.maxMessageFrame`.
    public static func encode(_ frame: Data) throws(FrameError) -> Data {
        notBuilt("A1")
    }
}

/// Cuts a byte stream into frames. The socket gives bytes in pieces of any
/// size. `append` takes each piece, and `next` gives each whole frame.
public struct RecordDecoder: Sendable {
    public init() {
        notBuilt("A1")
    }

    /// Adds bytes that the socket gave.
    public mutating func append(_ bytes: Data) {
        notBuilt("A1")
    }

    /// The next whole frame, without its prefix, or `nil` when more bytes
    /// are needed. `empty` when a length is 0 and `tooLarge` when a length is
    /// over the limit, both as soon as the 4 bytes of the length are there.
    /// After an error the decoder is of no more use.
    public mutating func next() throws(FrameError) -> Data? {
        notBuilt("A1")
    }
}
