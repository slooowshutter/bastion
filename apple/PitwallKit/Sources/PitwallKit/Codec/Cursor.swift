import Foundation

// Card A1. Positions in a log stream. CONTRACTS.md section 6, rule 4. The
// same rules as `engine/protocol/src/position.rs`.

/// What a viewer does with the next piece of a stream.
public enum Advance: Equatable, Sendable {
    /// The piece is the next one. The cursor moved.
    case applied
    /// The viewer already holds all of it. Drop it. The cursor did not move.
    case duplicate
    /// A part is missing, or the piece overlaps the cursor. The viewer must
    /// subscribe again. The cursor did not move.
    case gap
    /// The piece belongs to another epoch. Drop it. The cursor did not move.
    case wrongEpoch
}

/// The place of a viewer in the bytes of one terminal.
public struct TermCursor: Equatable, Sendable {
    public var epoch: UInt32
    /// Offset of the next byte that the viewer needs.
    public var offset: UInt64

    public init(epoch: UInt32, offset: UInt64) {
        self.epoch = epoch
        self.offset = offset
    }

    /// Judges an output frame (no `flagInput`, no `flagSnapshot`) of
    /// `payloadLength` bytes: another epoch is `wrongEpoch`. The same offset
    /// is `applied`, and `offset` grows. A frame that ends at or before
    /// `offset` is `duplicate`. Anything else is `gap`.
    public mutating func accept(_ header: TerminalHeader, payloadLength: Int) -> Advance {
        guard header.epoch == epoch else { return .wrongEpoch }
        if header.offset == offset {
            let (next, overflow) = offset.addingReportingOverflow(UInt64(max(0, payloadLength)))
            offset = overflow ? UInt64.max : next
            return .applied
        }
        let (end, overflow) = header.offset.addingReportingOverflow(UInt64(max(0, payloadLength)))
        if !overflow && end <= offset { return .duplicate }
        return .gap
    }
}

/// The place of a viewer in an event stream (`host`).
public struct SeqCursor: Equatable, Sendable {
    /// The last sequence number that the viewer applied.
    public var seq: UInt64

    public init(seq: UInt64) {
        self.seq = seq
    }

    /// `seq + 1` is `applied` (and the cursor moves), a lower or equal
    /// number is `duplicate`, a higher number is `gap`.
    public mutating func accept(_ seq: UInt64) -> Advance {
        if seq <= self.seq { return .duplicate }
        let (next, overflow) = self.seq.addingReportingOverflow(1)
        if !overflow && seq == next {
            self.seq = seq
            return .applied
        }
        return .gap
    }
}
