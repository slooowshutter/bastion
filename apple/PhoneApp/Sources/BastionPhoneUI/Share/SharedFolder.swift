import Foundation
import BastionKit
import os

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
        #if os(iOS)
        guard let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup) else {
            shareLog.error("no folder for the App Group \(appGroup, privacy: .public): the build is signed without it")
            return nil
        }
        return SharedFolder(url: url)
        #else
        // On a Mac the call answers a path even with no entitlement, and
        // reading it can ask the owner. The package's macOS build has no group.
        return nil
        #endif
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

    /// Where the bytes of `photoID` are. A photo ID that is not a UUID in
    /// lower case (an inbox that someone wrote by hand: "../../x") gives
    /// `shared-photos/.refused`, a file that nothing writes: no path is ever
    /// built from such an ID.
    public func photoURL(_ photoID: String) -> URL {
        guard Self.isPhotoID(photoID) else {
            shareLog.error("a shared photo ID that is not a UUID in lower case was refused")
            return photosFolder.appendingPathComponent(".refused")
        }
        return photosFolder.appendingPathComponent("\(photoID).jpg")
    }

    /// A UUID in lower case, as the host takes it (CONTRACTS-15.md 3).
    static func isPhotoID(_ photoID: String) -> Bool {
        photoID.utf8.count == 36 && photoID == photoID.lowercased() && UUID(uuidString: photoID) != nil
    }

    /// `shared-photos/`.
    private var photosFolder: URL { folder.url.appendingPathComponent("shared-photos", isDirectory: true) }

    /// `shared-inbox.json`.
    var fileURL: URL { folder.url.appendingPathComponent("shared-inbox.json") }

    private struct Stored: Codable {
        var items: [SharedItem]
    }

    /// Writes each photo of `photos` (by photo ID) to its file, then adds
    /// `item` at the end of the inbox, in place of an item with its ID.
    /// A broken file is moved aside and logged, and the item goes into a new
    /// one: a share is never refused for an older file. The photos are
    /// written under the coordination of the inbox file, so `remove` never
    /// sweeps a photo whose item is not listed yet.
    public func add(_ item: SharedItem, photos: [String: Data]) throws {
        try SharedFile.coordinated(writing: fileURL, options: .forMerging) { url in
            for (photoID, data) in photos.sorted(by: { $0.key < $1.key }) {
                guard Self.isPhotoID(photoID) else {
                    shareLog.error("a shared photo with an ID that is not a UUID in lower case was not written")
                    continue
                }
                try SharedFile.write(data, to: photoURL(photoID))
            }
            var items: [SharedItem]
            do {
                items = try load(url)
            } catch let error as DecodingError {
                // Only a file that does not parse: one that cannot be read stays, and the error goes up.
                shareLog.error("shared-inbox.json did not parse, moved aside: \(String(describing: error), privacy: .public)")
                items = []
            }
            items.removeAll { $0.ideaID == item.ideaID }
            items.append(item)
            try save(items, to: url)
        }
    }

    /// Marks the item of `ideaID` as sent. No item: nothing.
    public func markSent(_ ideaID: String) throws {
        try SharedFile.coordinated(writing: fileURL, options: .forMerging) { url in
            var items = try load(url)
            guard let index = items.firstIndex(where: { $0.ideaID == ideaID }), !items[index].sent else { return }
            items[index].sent = true
            try save(items, to: url)
        }
    }

    /// Every item, oldest first; none when there is no file.
    public func items() throws -> [SharedItem] {
        try SharedFile.coordinated(reading: fileURL) { url in try load(url) }
    }

    /// Removes the items of `ideaIDs` and their photo files that are still
    /// there (the app moves the files away first, 4.7), and every photo
    /// file that no item lists (left by a crash between a write and its
    /// item). All under the coordination of the inbox file, as `add`: a
    /// sweep outside it could take the photos of an `add` on its way.
    public func remove(_ ideaIDs: Set<String>) throws {
        try SharedFile.coordinated(writing: fileURL, options: .forMerging) { url in
            let items = try load(url)
            let kept = items.filter { !ideaIDs.contains($0.ideaID) }
            if kept.count < items.count { try save(kept, to: url) }
            // After the items: a crash between the two leaves a file with no
            // item, which the next sweep takes, never an item with no file.
            // Names only, compared with the names in the folder: no path is built from an ID.
            let listed = Set(kept.flatMap { $0.photos.map(\.photoID) }.filter(Self.isPhotoID).map { "\($0).jpg" })
            let files: [String]
            do {
                files = try FileManager.default.contentsOfDirectory(atPath: photosFolder.path)
            } catch CocoaError.fileReadNoSuchFile {
                return
            }
            // Each name comes from the folder itself, so each path stays in it.
            for file in files where file.hasSuffix(".jpg") && !listed.contains(file) {
                do {
                    try FileManager.default.removeItem(at: photosFolder.appendingPathComponent(file))
                } catch CocoaError.fileNoSuchFile {
                    // Gone already.
                }
            }
        }
    }

    /// The items of the file at `url`; none when there is none. A file that
    /// does not parse is moved aside and the error thrown.
    private func load(_ url: URL) throws -> [SharedItem] {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch CocoaError.fileReadNoSuchFile {
            return []
        }
        do {
            return try JSONDecoder().decode(Stored.self, from: data).items
        } catch {
            SharedFile.moveAside(url)
            throw error
        }
    }

    /// No items removes the file.
    private func save(_ items: [SharedItem], to url: URL) throws {
        guard !items.isEmpty else {
            do {
                try FileManager.default.removeItem(at: url)
            } catch CocoaError.fileNoSuchFile {
                // Nothing was there.
            }
            return
        }
        try SharedFile.write(try SharedFile.encode(Stored(items: items)), to: url)
    }
}

/// `hosts.json` of the shared folder: a copy of the app's host records,
/// written by the app (4.7), read by the extension (5.3).
public struct SharedHosts: Sendable {
    public let folder: SharedFolder

    public init(folder: SharedFolder) {
        self.folder = folder
    }

    /// `hosts.json`.
    var fileURL: URL { folder.url.appendingPathComponent("hosts.json") }

    /// Out of backups, as the app's own records file: a record restored to
    /// another phone has no key there (CONTRACTS-7.md 9.2). Set after each
    /// write, since an atomic write makes a new file.
    public func write(_ records: [HostRecord]) throws {
        try SharedFile.coordinated(writing: fileURL, options: .forReplacing) { url in
            try SharedFile.write(try SharedFile.encode(records), to: url)
            var file = url
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try file.setResourceValues(values)
        }
    }

    /// None when there is no file.
    public func read() throws -> [HostRecord] {
        try SharedFile.coordinated(reading: fileURL) { url in
            let data: Data
            do {
                data = try Data(contentsOf: url)
            } catch CocoaError.fileReadNoSuchFile {
                return []
            }
            return try JSONDecoder().decode([HostRecord].self, from: data)
        }
    }
}

let shareLog = Logger(subsystem: "com.marclamy.bastion", category: "share")

/// The file work of the shared folder: two processes use it, so each read
/// and write is under `NSFileCoordinator`, and each file is written whole.
private enum SharedFile {
    static func coordinated<T>(
        writing url: URL, options: NSFileCoordinator.WritingOptions, _ body: (URL) throws -> T
    ) throws -> T {
        var failure: NSError?
        var result: Result<T, any Error>?
        NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: url, options: options, error: &failure) { url in
            result = Result { try body(url) }
        }
        return try outcome(result, failure)
    }

    static func coordinated<T>(reading url: URL, _ body: (URL) throws -> T) throws -> T {
        var failure: NSError?
        var result: Result<T, any Error>?
        NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: url, options: [], error: &failure) { url in
            result = Result { try body(url) }
        }
        return try outcome(result, failure)
    }

    private static func outcome<T>(_ result: Result<T, any Error>?, _ failure: NSError?) throws -> T {
        if let failure { throw failure }
        // The coordinator runs the block or gives an error, so this does not happen.
        guard let result else { throw CocoaError(.fileLocking) }
        return try result.get()
    }

    static func encode(_ value: some Encodable) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        return try encoder.encode(value)
    }

    /// Atomically, and open after the first unlock as `ideas-pending.json`:
    /// the app imports at a start that the phone may make while locked.
    static func write(_ data: Data, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        #if os(iOS)
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try data.write(to: url, options: .atomic)
        #endif
    }

    /// As `PendingIdeasFile`: kept beside, never written over, readable by hand.
    static func moveAside(_ url: URL) {
        let aside = url.appendingPathExtension("broken-\(Int(Date().timeIntervalSince1970))")
        do {
            try FileManager.default.moveItem(at: url, to: aside)
        } catch {
            shareLog.error("\(url.lastPathComponent, privacy: .public) could not be moved aside: \(String(describing: error), privacy: .public)")
        }
    }
}
