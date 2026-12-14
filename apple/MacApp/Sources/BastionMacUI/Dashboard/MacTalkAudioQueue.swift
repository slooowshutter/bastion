import AVFoundation
import BastionKit
import Foundation

/// Retain the scheduled buffers until playback completes. Only the unrendered
/// tail moves to a replacement engine, with fresh completion identities.
@MainActor struct MacTalkAudioQueue {
    struct Piece {
        let id = UUID()
        let buffer: AVAudioPCMBuffer
        let start: AVAudioFramePosition
        var end: AVAudioFramePosition { start + AVAudioFramePosition(buffer.frameLength) }
    }

    private(set) var pending: [Piece] = []

    static func format() throws -> AVAudioFormat {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: Double(Limits.talkSampleHz), channels: 1) else {
            throw MacTalkAudioError.unavailable
        }
        return format
    }

    mutating func append(_ pcm: Data, at frame: AVAudioFramePosition) throws -> Piece? {
        let stride = MemoryLayout<Int16>.size
        guard !pcm.isEmpty, pcm.count <= Limits.maxMessageFrame, pcm.count.isMultiple(of: stride) else {
            throw MacTalkAudioError.invalidPCM
        }
        guard pending.count < Limits.talkAudioQueue else { return nil }
        let frames = AVAudioFrameCount(pcm.count / stride)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: try Self.format(), frameCapacity: frames),
              let output = buffer.floatChannelData?[0] else { throw MacTalkAudioError.unavailable }
        buffer.frameLength = frames
        pcm.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            for index in 0..<Int(frames) {
                let offset = index * stride
                let bits = UInt16(bytes[offset]) | UInt16(bytes[offset + 1]) << 8
                output[index] = Float(Int16(bitPattern: bits)) / -Float(Int16.min)
            }
        }
        let piece = Piece(buffer: buffer, start: max(frame, pending.last?.end ?? 0))
        pending.append(piece)
        return piece
    }

    mutating func completed(_ id: UUID) {
        guard let index = pending.firstIndex(where: { $0.id == id }) else { return }
        pending.removeFirst(index + 1)
    }

    mutating func clear() { pending.removeAll() }

    mutating func resume(after frame: AVAudioFramePosition) throws {
        let previous = pending
        clear()
        for piece in previous where frame < piece.end {
            let buffer: AVAudioPCMBuffer
            if frame > piece.start {
                let remaining = AVAudioFrameCount(piece.end - frame)
                guard let tail = AVAudioPCMBuffer(pcmFormat: piece.buffer.format, frameCapacity: remaining),
                      let output = tail.floatChannelData?[0], let input = piece.buffer.floatChannelData?[0] else {
                    throw MacTalkAudioError.unavailable
                }
                tail.frameLength = remaining
                output.update(from: input.advanced(by: Int(frame - piece.start)), count: Int(remaining))
                buffer = tail
            } else {
                buffer = piece.buffer
            }
            pending.append(Piece(buffer: buffer, start: pending.last?.end ?? 0))
        }
    }
}
