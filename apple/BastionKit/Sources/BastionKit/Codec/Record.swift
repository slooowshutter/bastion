import Foundation

// Card A1. Records on the local socket. CONTRACTS.md section 2.3: a u32
// little-endian length, then that many bytes of frame. The length is 1 to
// `Limits.maxMessageFrame`.

public enum RecordCodec {
    /// Makes one record: the length of `frame`, then `frame`. `empty` for 0
    /// bytes, `tooLarge` over `Limits.maxMessageFrame`.
    public static func encode(_ frame: Data) throws(FrameError) -> Data {
        guard !frame.isEmpty else { throw .empty }
        guard frame.count <= Limits.maxMessageFrame else {
            throw .tooLarge(length: frame.count, max: Limits.maxMessageFrame)
        }
        var out = Data(capacity: 4 + frame.count)
        let length = UInt32(frame.count)
        for i in 0..<4 {
            out.append(UInt8(truncatingIfNeeded: length >> (8 * i)))
        }
        out.append(frame)
        return out
    }
}

/// Cuts a byte stream into frames. The socket gives bytes in pieces of any
/// size. `append` takes each piece, and `next` gives each whole frame.
public struct RecordDecoder: Sendable {
    private var buffer = Data()

    public init() {}

    /// Adds bytes that the socket gave.
    public mutating func append(_ bytes: Data) {
        buffer.append(bytes)
    }

    /// The next whole frame, without its prefix, or `nil` when more bytes
    /// are needed. `empty` when a length is 0 and `tooLarge` when a length is
    /// over the limit, both as soon as the 4 bytes of the length are there.
    /// After an error the decoder is of no more use.
    public mutating func next() throws(FrameError) -> Data? {
        guard buffer.count >= 4 else { return nil }
        let base = buffer.startIndex
        var length: UInt32 = 0
        for i in 0..<4 {
            length |= UInt32(buffer[base + i]) << (8 * i)
        }
        guard length != 0 else { throw .empty }
        guard Int(length) <= Limits.maxMessageFrame else {
            throw .tooLarge(length: Int(length), max: Limits.maxMessageFrame)
        }
        let whole = 4 + Int(length)
        guard buffer.count >= whole else { return nil }
        let frame = Data(buffer[(base + 4)..<(base + whole)])
        buffer.removeFirst(whole)
        return frame
    }
}
