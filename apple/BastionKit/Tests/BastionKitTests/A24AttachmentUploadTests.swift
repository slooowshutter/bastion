import Foundation
import Testing
@testable import BastionKit

// Acceptance tests of card A24 (CONTRACTS-3.md 15.1 and 15.3).

/// A host that takes parts as the engine does: by offset, with no state but the bytes.
private actor FakeHost {
    var held = Data()
    var parts: [BNUploadAttachment] = []
    /// Answers to give instead of the real one, in order (then the real one).
    var lies: [BNUploadStatus] = []
    var fail: CommandError?

    init(lies: [BNUploadStatus] = [], fail: CommandError? = nil) {
        self.lies = lies
        self.fail = fail
    }

    func take(_ part: BNUploadAttachment) throws -> BNUploadStatus {
        parts.append(part)
        if let fail { throw fail }
        if part.offset == UInt64(held.count) {
            held.append(part.data)
        }
        if !lies.isEmpty { return lies.removeFirst() }
        var status = BNUploadStatus()
        status.received = UInt64(held.count)
        if part.last && UInt64(held.count) == part.totalBytes {
            status.complete = true
            status.path = ".context/attachments/\(part.uploadID)/\(part.name)"
        }
        return status
    }
}

private final class Seen: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [Double] = []
    func add(_ value: Double) { lock.lock(); values.append(value); lock.unlock() }
    var all: [Double] { lock.lock(); defer { lock.unlock() }; return values }
}

private func bytes(_ count: Int) -> Data {
    Data((0..<count).map { UInt8($0 % 251) })
}

@Test func a24_aFileOfTwoAndAHalfChunksGoesInThreePartsInOrder() async throws {
    let host = FakeHost()
    let seen = Seen()
    let data = bytes(Limits.uploadChunkMaxBytes * 2 + Limits.uploadChunkMaxBytes / 2)
    let attachment = try await AttachmentUpload.send(
        data, name: "shot.png", mediaType: "image/png", workspaceID: "w1", uploadID: "u1",
        through: { try await host.take($0) }, progress: { seen.add($0) })
    let parts = await host.parts
    #expect(parts.map(\.offset) == [0, UInt64(Limits.uploadChunkMaxBytes), UInt64(Limits.uploadChunkMaxBytes * 2)])
    #expect(parts.map(\.last) == [false, false, true])
    #expect(parts.allSatisfy { $0.uploadID == "u1" && $0.name == "shot.png" && $0.mediaType == "image/png" && $0.workspaceID == "w1" && $0.totalBytes == UInt64(data.count) })
    #expect(parts.allSatisfy { $0.data.count <= Limits.uploadChunkMaxBytes })
    #expect(await host.held == data)
    #expect(attachment.path == ".context/attachments/u1/shot.png")
    #expect(attachment.mediaType == "image/png")
    #expect(seen.all.last == 1)
    #expect(seen.all.dropLast().allSatisfy { $0 < 1 })
    #expect(seen.all == seen.all.sorted())
}

@Test func a24_theNextPartStartsWhereTheHostSaysItStopped() async throws {
    // The host lost the first part once: it answers received 0.
    var lost = BNUploadStatus()
    lost.received = 0
    let host = FakeHost(lies: [lost])
    let data = bytes(Limits.uploadChunkMaxBytes + 10)
    _ = try await AttachmentUpload.send(
        data, name: "a.bin", mediaType: "application/octet-stream", workspaceID: "w", uploadID: "u",
        through: { try await host.take($0) }, progress: { _ in })
    let offsets = await host.parts.map(\.offset)
    #expect(offsets == [0, 0, UInt64(Limits.uploadChunkMaxBytes)])
    #expect(await host.held == data)
}

@Test func a24_aFileAboveTheLimitSendsNothing() async throws {
    let host = FakeHost()
    let big = Data(count: Limits.attachmentMaxBytes + 1)
    await #expect(throws: AttachmentUploadError.tooLarge(bytes: Limits.attachmentMaxBytes + 1)) {
        _ = try await AttachmentUpload.send(
            big, name: "big", mediaType: "application/octet-stream", workspaceID: "w",
            through: { try await host.take($0) }, progress: { _ in })
    }
    #expect(await host.parts.isEmpty)
}

@Test func a24_anEmptyFileIsOnePartWithLast() async throws {
    let host = FakeHost()
    let seen = Seen()
    let attachment = try await AttachmentUpload.send(
        Data(), name: "empty.txt", mediaType: "text/plain", workspaceID: "w", uploadID: "u",
        through: { try await host.take($0) }, progress: { seen.add($0) })
    let parts = await host.parts
    #expect(parts.count == 1 && parts[0].last && parts[0].data.isEmpty)
    #expect(attachment.path == ".context/attachments/u/empty.txt")
    #expect(seen.all == [1])
}

@Test func a24_anErrorOfTheHostEndsTheUpload() async throws {
    let host = FakeHost(fail: CommandError(code: .failedPrecondition, message: "this workspace is not ready"))
    await #expect(throws: CommandError(code: .failedPrecondition, message: "this workspace is not ready")) {
        _ = try await AttachmentUpload.send(
            bytes(10), name: "a", mediaType: "text/plain", workspaceID: "w",
            through: { try await host.take($0) }, progress: { _ in })
    }
    #expect(await host.parts.count == 1)
}

@Test func a24_mediaTypes() {
    #expect(AttachmentUpload.mediaType(forFileName: "shot.png") == "image/png")
    #expect(AttachmentUpload.mediaType(forFileName: "notes.md") == "text/markdown")
    #expect(AttachmentUpload.mediaType(forFileName: "data") == "application/octet-stream")
}
