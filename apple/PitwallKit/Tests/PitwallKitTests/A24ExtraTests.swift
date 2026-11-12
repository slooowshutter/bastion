import Foundation
import Testing
@testable import PitwallKit

// Extra tests of card A24 (CONTRACTS-3.md 15.1 and 15.3) for what the
// acceptance tests do not reach.

/// A host that takes parts by offset, as the engine does.
private actor OneChunkHost {
    var held = Data()
    var parts: [PWUploadAttachment] = []

    func take(_ part: PWUploadAttachment) -> PWUploadStatus {
        parts.append(part)
        if part.offset == UInt64(held.count) {
            held.append(part.data)
        }
        var status = PWUploadStatus()
        status.received = UInt64(held.count)
        if part.last && UInt64(held.count) == part.totalBytes {
            status.complete = true
            status.path = ".context/attachments/\(part.uploadID)/\(part.name)"
        }
        return status
    }
}

/// A host that lost the file: it always answers `received` 0.
private actor LostHost {
    var parts: [PWUploadAttachment] = []

    func take(_ part: PWUploadAttachment) -> PWUploadStatus {
        parts.append(part)
        return PWUploadStatus()
    }
}

@Test func a24_oneChunkIsOnePartWithLast() async throws {
    let host = OneChunkHost()
    let data = Data(repeating: 7, count: Limits.uploadChunkMaxBytes)
    let attachment = try await AttachmentUpload.send(
        data, name: "one.bin", mediaType: "application/octet-stream", workspaceID: "w", uploadID: "u",
        through: { await host.take($0) }, progress: { _ in })
    let parts = await host.parts
    #expect(parts.count == 1)
    #expect(parts[0].last)
    #expect(parts[0].offset == 0)
    #expect(parts[0].data.count == Limits.uploadChunkMaxBytes)
    #expect(attachment.path == ".context/attachments/u/one.bin")
}

@Test func a24_threeAnswersWithNoNewByteFailTheUpload() async throws {
    let host = LostHost()
    await #expect(throws: AttachmentUploadError.noProgress) {
        _ = try await AttachmentUpload.send(
            Data(repeating: 1, count: Limits.uploadChunkMaxBytes + 1), name: "lost.bin",
            mediaType: "application/octet-stream", workspaceID: "w", uploadID: "u",
            through: { await host.take($0) }, progress: { _ in })
    }
    #expect(await host.parts.count == 3)
}

@Test func a24_mediaTypeIgnoresTheCaseAndFallsBack() {
    #expect(AttachmentUpload.mediaType(forFileName: "photo.JPG") == "image/jpeg")
    #expect(AttachmentUpload.mediaType(forFileName: "README") == "application/octet-stream")
}
