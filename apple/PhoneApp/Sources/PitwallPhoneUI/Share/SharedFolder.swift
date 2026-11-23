import Foundation
import PitwallKit

// Card A1502 (CONTRACTS-15.md 5.4). The folder that the app and its share
// extension share (the App Group), with the inbox of what the extension
// saved and a copy of the host records for the extension to dial.

/// The App Group's folder, or a folder that a test gives.
public struct SharedFolder: Sendable {
    /// The App Group of the app and of its share extension (5.1).
    public static let appGroup = "group.com.marclamy.bastion"

    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    /// The folder of `appGroup`; nil where the process has no App Group
    /// (the macOS build of the package, a test, a build signed with no group).
    public static func standard() -> SharedFolder? {
        notBuilt("A1502")
    }

    /// `shared-inbox.json` and `shared-photos/` here.
    public var inbox: SharedInbox { SharedInbox(folder: self) }

    /// `hosts.json` here.
    public var hosts: SharedHosts { SharedHosts(folder: self) }
}

/// One photo of a shared item, its bytes in `shared-photos/<photo_id>.jpg`.
public struct SharedPhoto: Codable, Equatable, Sendable {
    /// A UUID in lower case.
    public var photoID: String
    public var width: Int
    public var height: Int
    /// The size of the file.
    public var bytes: Int

    public init(photoID: String, width: Int, height: Int, bytes: Int) {
        self.photoID = photoID
        self.width = width
        self.height = height
        self.bytes = bytes
    }

    enum CodingKeys: String, CodingKey {
        case photoID = "photo_id"
        case width, height, bytes
    }
}

/// One idea that the share extension saved (5.2, "The idea"). `source` is
/// always `shared`.
public struct SharedItem: Codable, Equatable, Sendable {
    /// A UUID in lower case.
    public var ideaID: String
    public var title: String
    /// The note.
    public var body: String
    /// The clean link, or empty.
    public var url: String
    public var createdMs: Int64
    public var photos: [SharedPhoto]
    /// The host answered its `save_idea` (5.3 point 2): the app does not
    /// save it again (4.7).
    public var sent: Bool

    public init(ideaID: String, title: String, body: String, url: String, createdMs: Int64, photos: [SharedPhoto], sent: Bool = false) {
        self.ideaID = ideaID
        self.title = title
        self.body = body
        self.url = url
        self.createdMs = createdMs
        self.photos = photos
        self.sent = sent
    }

    enum CodingKeys: String, CodingKey {
        case ideaID = "idea_id"
        case title, body, url
        case createdMs = "created_ms"
        case photos, sent
    }
}

/// `shared-inbox.json` and `shared-photos/` of the shared folder. Two
/// processes write it, so every read and write is under `NSFileCoordinator`;
/// the file is written atomically, with
/// `completeFileProtectionUntilFirstUserAuthentication` on iOS. A file that
/// does not parse is moved aside (`.broken-<time>`) and the error thrown, as
/// `PendingIdeasFile` does.
public struct SharedInbox: Sendable {
    public let folder: SharedFolder

    public init(folder: SharedFolder) {
        self.folder = folder
    }

    /// Where the bytes of `photoID` are.
    public func photoURL(_ photoID: String) -> URL {
        folder.url.appendingPathComponent("shared-photos", isDirectory: true).appendingPathComponent("\(photoID).jpg")
    }

    /// Writes each photo of `photos` (by photo ID) to its file, then adds
    /// `item` at the end of the inbox, in place of an item with its ID.
    public func add(_ item: SharedItem, photos: [String: Data]) throws {
        notBuilt("A1502")
    }

    /// Marks the item of `ideaID` as sent. No item: nothing.
    public func markSent(_ ideaID: String) throws {
        notBuilt("A1502")
    }

    /// Every item, oldest first; none when there is no file.
    public func items() throws -> [SharedItem] {
        notBuilt("A1502")
    }

    /// Removes the items of `ideaIDs` and their photo files that are still
    /// there (the app moves the files away first, 4.7).
    public func remove(_ ideaIDs: Set<String>) throws {
        notBuilt("A1502")
    }
}

/// `hosts.json` of the shared folder: a copy of the app's host records,
/// written by the app (4.7), read by the extension (5.3).
public struct SharedHosts: Sendable {
    public let folder: SharedFolder

    public init(folder: SharedFolder) {
        self.folder = folder
    }

    public func write(_ records: [HostRecord]) throws {
        notBuilt("A1502")
    }

    /// None when there is no file.
    public func read() throws -> [HostRecord] {
        notBuilt("A1502")
    }
}
