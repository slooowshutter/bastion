import Foundation
import PitwallKit

// Card A1501 (CONTRACTS-15.md 4.2). `idea-photos/` in the folder of the
// phone: the JPEG of each photo of an idea, written the moment it is added,
// with the file protection of `ideas-pending.json`. The photos never pass
// through that file. After a save the folder is the cache: a photo that is
// here is never read from the host.

/// The folder of the photos of the ideas.
struct IdeaPhotoFiles: Sendable {
    let url: URL

    /// `<folder>/idea-photos/`.
    init(folder: PhoneFolder) {
        self.init(url: folder.url.appendingPathComponent("idea-photos", isDirectory: true))
    }

    init(url: URL) {
        self.url = url
    }

    /// Where the bytes of `photoID` are.
    func file(_ photoID: String) -> URL {
        url.appendingPathComponent("\(photoID).jpg")
    }

    func has(_ photoID: String) -> Bool {
        FileManager.default.fileExists(atPath: file(photoID).path)
    }

    /// The bytes of `photoID`; nil when the phone does not have them.
    func read(_ photoID: String) throws -> Data? {
        do {
            return try Data(contentsOf: file(photoID))
        } catch CocoaError.fileReadNoSuchFile {
            return nil
        }
    }

    /// Writes the bytes of `photoID`, atomically. The file stays readable
    /// while the phone is locked (after its first unlock), as the pending
    /// file: a save goes out with the screen off.
    func write(_ data: Data, photoID: String) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        #if os(iOS)
        try data.write(to: file(photoID), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try data.write(to: file(photoID), options: .atomic)
        #endif
    }

    /// Moves a file of the shared inbox here (4.7). A photo that is here
    /// already stays, and the other file is left for the inbox to remove.
    func take(_ source: URL, photoID: String) throws {
        guard !has(photoID) else { return }
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: source, to: file(photoID))
        #if os(iOS)
        // A move keeps the protection of the shared folder: set this folder's.
        try FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: file(photoID).path)
        #endif
    }

    /// Removes the file of `photoID`; nothing when there is none. An error
    /// is logged with its cause: a file left over costs only room.
    func remove(_ photoID: String) {
        do {
            try FileManager.default.removeItem(at: file(photoID))
        } catch CocoaError.fileNoSuchFile {
            // Never written, or removed already.
        } catch {
            ideasLog.error("photo \(photoID, privacy: .public) cannot be removed: \(String(describing: error), privacy: .public)")
        }
    }
}
