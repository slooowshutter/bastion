import BastionKit
import Compression
import CoreGraphics
import Foundation
import Network

/// One RFB connection. Reading runs away from the UI, with at most one
/// outstanding framebuffer request. Pointer and key messages never wait for it.
actor VNCStream {
    nonisolated let connection: NWConnection
    private var buffered = Data()

    init(connection: NWConnection) {
        self.connection = connection
    }

    private func read(_ count: Int) async throws -> Data {
        var result = Data()
        result.reserveCapacity(count)
        while result.count < count {
            try Task.checkCancellation()
            if buffered.isEmpty {
                buffered = try await withCheckedThrowingContinuation { continuation in
                    connection.receive(minimumIncompleteLength: 1, maximumLength: Limits.forwardChunkBytes) { bytes, _, _, error in
                        if let error {
                            continuation.resume(throwing: error)
                        } else if let bytes, !bytes.isEmpty {
                            continuation.resume(returning: bytes)
                        } else {
                            continuation.resume(throwing: VNC.Failure.closed)
                        }
                    }
                }
            }
            let take = min(count - result.count, buffered.count)
            result.append(buffered.prefix(take))
            buffered.removeFirst(take)
        }
        return result
    }

    private func number(_ count: Int) async throws -> Int {
        try await read(count).reduce(0) { ($0 << 8) | Int($1) }
    }

    private func readText() async throws -> Data {
        let length = try await number(4)
        guard length <= Limits.maxMessageFrame else { throw VNC.Failure.invalidMessage }
        return try await read(length)
    }

    private func send(_ bytes: Data) async throws {
        try Task.checkCancellation()
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(content: bytes, completion: .contentProcessed { error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume() }
            })
        }
    }

    func open(password: String) async throws -> VNCDisplay {
        let banner = String(decoding: try await read(12), as: UTF8.self)
        let version: String
        switch banner {
        case "RFB 003.889\n", "RFB 003.008\n": version = "RFB 003.008\n"
        case "RFB 003.007\n", "RFB 003.003\n": version = banner
        default: throw VNC.Failure.unsupportedVersion
        }
        try await send(Data(version.utf8))
        // Type 2 is VNC password authentication. Never accept a server's
        // offer to connect without authentication or send Mac login details.
        let legacy = version == "RFB 003.003\n"
        let typeOrCount = try await number(legacy ? 4 : 1)
        if typeOrCount == 0 {
            let reason = String(decoding: try await readText(), as: UTF8.self)
            throw VNC.Failure.refused(reason.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        if legacy {
            guard typeOrCount == 2 else { throw VNC.Failure.passwordRequired }
        } else {
            guard try await read(typeOrCount).contains(2) else { throw VNC.Failure.passwordRequired }
            try await send(Data([2]))
        }
        let challenge = try await read(16)
        try await send(VNC.response(to: challenge, password: password))
        guard try await number(4) == 0 else { throw VNC.Failure.rejected }
        try await send(Data([1])) // Shared, so another viewer isn't disconnected.
        let width = try await number(2)
        let height = try await number(2)
        let display = try VNCDisplay(width: width, height: height)
        _ = try await read(16) // The server's pixel format is replaced before the first request.
        _ = try await readText()
        try await send(VNCDisplay.format + VNC.encodings + VNC.request(width: width, height: height, incremental: false))
        return display
    }

    func watch(_ initial: VNCDisplay, onResize: @Sendable () async -> Void = {},
               frame: @Sendable (CGImage) async -> Void) async throws {
        var screen = initial
        let inflater = VNCInflater()
        while true {
            switch try await number(1) {
            case 0:
                _ = try await read(1)
                let count = try await number(2)
                var resized = false
                var changed = false
                for index in 0..<count {
                    let rect = try await VNCDisplay.Rect(x: number(2), y: number(2), width: number(2), height: number(2))
                    switch VNC.Encoding(rawValue: UInt32(try await number(4))) {
                    case .raw:
                        try screen.check(rect)
                        let pixels = try await read(rect.count)
                        try screen.draw(pixels, in: rect)
                        changed = true
                    case .zlib:
                        try screen.check(rect)
                        let length = try await number(4)
                        guard length > 0, length <= Limits.attachmentMaxBytes else { throw VNC.Failure.invalidMessage }
                        let compressed = try await read(length)
                        try screen.draw(inflater.decode(compressed, count: rect.count), in: rect)
                        changed = true
                    case .copyRect:
                        let x = try await number(2)
                        let y = try await number(2)
                        try screen.copy(x: x, y: y, to: rect)
                        changed = true
                    case .desktopSize:
                        guard index == count - 1 else { throw VNC.Failure.invalidMessage }
                        await onResize()
                        screen = try VNCDisplay(width: rect.width, height: rect.height)
                        resized = true
                    case .richCursor:
                        let length = rect.count + ((rect.width + 7) / 8) * rect.height
                        guard length <= Limits.maxMessageFrame else { throw VNC.Failure.invalidMessage }
                        _ = try await read(length)
                    case nil: throw VNC.Failure.invalidMessage
                    }
                }
                try await send(VNC.request(width: screen.width, height: screen.height, incremental: !resized))
                if changed && !resized { try await frame(screen.image()) }
            case 2: continue // Bell
            case 3:
                // Consume server clipboard messages without touching the phone's clipboard.
                _ = try await read(3)
                _ = try await readText()
            default: throw VNC.Failure.invalidMessage
            }
        }
    }
}

/// RFB carries one continuous zlib stream across rectangles. Compression
/// expects raw DEFLATE, so only the first rectangle has a header to remove.
final class VNCInflater {
    private static let emptyBlock = Data([0, 0, 0, 255, 255])
    private var filter: OutputFilter?
    private var output = Data()
    private var expected = 0

    func decode(_ data: Data, count: Int) throws -> Data {
        var bytes = data
        if filter == nil {
            guard bytes.count > 2 else { throw VNC.Failure.invalidMessage }
            let method = Int(bytes.removeFirst())
            let flags = Int(bytes.removeFirst())
            guard method & 15 == 8, method >> 4 <= 7, flags & 32 == 0,
                  (method * 256 + flags).isMultiple(of: 31) else { throw VNC.Failure.invalidMessage }
            filter = try OutputFilter(.decompress, using: .zlib) { [weak self] chunk in
                guard let self, let chunk else { return }
                guard chunk.count <= expected - output.count else { throw VNC.Failure.invalidMessage }
                output.append(chunk)
            }
        }
        expected = count
        defer { output = Data() }
        try filter?.write(bytes)
        // After Z_SYNC_FLUSH the stream is byte-aligned. Empty stored blocks
        // drain pending output without closing the stream or changing its dictionary.
        if bytes.suffix(4).elementsEqual(Self.emptyBlock.dropFirst()) {
            while true {
                let previous = output.count
                try filter?.write(Self.emptyBlock)
                if output.count == previous { break }
            }
        }
        guard output.count == count else { throw VNC.Failure.invalidMessage }
        return output
    }
}
