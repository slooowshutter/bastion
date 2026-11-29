import Foundation
import UniformTypeIdentifiers

// Card A24. One file that the owner attached goes to the host in parts
// (CONTRACTS-3.md sections 15.1 and 15.3).

/// Why an upload stopped.
public enum AttachmentUploadError: Error, Equatable, Sendable {
    /// The file is larger than `Limits.attachmentMaxBytes`. Nothing was sent.
    case tooLarge(bytes: Int)
    /// Three answers in a row gave no new byte: the host does not take the
    /// parts of this file.
    case noProgress
    /// The host answered `complete` with no path. A fault of the host.
    case noPath
}

public enum AttachmentUpload {
    /// Sends `data` as one attachment of a workspace and gives the block of
    /// a prompt for it (`path` from the host, and `mediaType`).
    ///
    /// - `data` above `Limits.attachmentMaxBytes`: `tooLarge`, and `send` is
    ///   never called.
    /// - The parts are `Limits.uploadChunkMaxBytes` long at most, the last
    ///   one shorter, and sent one after the other through `send`: the next
    ///   part waits for the answer of the one before. Each part has the same
    ///   `uploadID`, `name`, `mediaType` and `totalBytes`, its `offset`, and
    ///   `last` true only when it ends at `totalBytes`. A file of 0 bytes is
    ///   one part of 0 bytes with `last`.
    /// - The next part starts at `received` of the answer (15.1 rule 3): a
    ///   host that lost a part makes the upload send it again, and one that
    ///   holds more makes it go on from there.
    /// - Three answers in a row whose `received` is not above the offset of
    ///   the part that was sent: `noProgress`.
    /// - `progress` gets `received / totalBytes` after each answer, never
    ///   above 0.999 before `complete`, and 1 when `complete` comes. A file of
    ///   0 bytes gets only 1.
    /// - An error that `send` throws (a `CommandError` of the host, a cut
    ///   connection that did not come back) ends the upload with that error.
    public static func send(
        _ data: Data,
        name: String,
        mediaType: String,
        workspaceID: String,
        uploadID: String = BastionID.make(),
        through send: @Sendable (BNUploadAttachment) async throws -> BNUploadStatus,
        progress: @Sendable (Double) -> Void
    ) async throws -> BNAttachment {
        guard data.count <= Limits.attachmentMaxBytes else {
            throw AttachmentUploadError.tooLarge(bytes: data.count)
        }
        let total = data.count
        // Where the next part starts. It follows `received` of each answer.
        var sent = 0
        // How many answers in a row gave no new byte.
        var idle = 0
        while true {
            let end = min(sent + Limits.uploadChunkMaxBytes, total)
            var part = BNUploadAttachment()
            part.workspaceID = workspaceID
            part.uploadID = uploadID
            part.name = name
            part.mediaType = mediaType
            part.totalBytes = UInt64(total)
            part.offset = UInt64(sent)
            part.data = data.subdata(in: sent..<end)
            part.last = end == total

            let status = try await send(part)
            if status.complete {
                guard !status.path.isEmpty else { throw AttachmentUploadError.noPath }
                progress(1)
                var attachment = BNAttachment()
                attachment.path = status.path
                attachment.mediaType = mediaType
                return attachment
            }
            let received = min(Int(status.received), total)
            if total > 0 {
                progress(min(Double(received) / Double(total), 0.999))
            }
            if received > sent {
                idle = 0
            } else {
                idle += 1
                if idle >= 3 { throw AttachmentUploadError.noProgress }
            }
            sent = received
        }
    }

    /// The media type for a file name, by its extension, with no regard to
    /// case: the preferred MIME type of `UTType(filenameExtension:)`, else
    /// `application/octet-stream` (also for a name with no extension).
    public static func mediaType(forFileName name: String) -> String {
        let ext = (name as NSString).pathExtension.lowercased()
        guard !ext.isEmpty, let type = UTType(filenameExtension: ext), let mime = type.preferredMIMEType else {
            return "application/octet-stream"
        }
        return mime
    }
}
