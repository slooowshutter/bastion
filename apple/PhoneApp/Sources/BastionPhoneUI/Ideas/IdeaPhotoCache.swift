import CoreGraphics
import Foundation
import ImageIO
import Observation
import SwiftUI

// Card A1501 (CONTRACTS-15.md 4.2, 4.4, 4.5). The photos as the screens
// draw them: decoded at the size a screen needs, off the main actor, and
// kept in memory for a while. The bytes come from `IdeasStore.photoData`:
// the file of `idea-photos/`, else one read from the host.

/// One photo, decoded, for a screen. Two pictures are equal when they are
/// the same decoded image.
struct PhotoPicture: Equatable, Sendable {
    var image: CGImage

    var width: Int { image.width }
    var height: Int { image.height }

    static func == (left: PhotoPicture, right: PhotoPicture) -> Bool { left.image === right.image }

    /// For SwiftUI, at the pixel scale of the decoded image.
    var swiftUI: Image { Image(decorative: image, scale: 1) }

    /// `data` decoded with its long edge at most `edge` pixels; nil when it
    /// is no image.
    static func decode(_ data: Data, edge: Int) -> PhotoPicture? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: edge,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary).map(PhotoPicture.init)
    }
}

/// One photo as a screen shows it: its shape is known before its picture.
struct IdeaPhotoTile: Equatable, Sendable, Identifiable {
    var id: String
    var width: Int
    var height: Int
    /// Nil while it loads, or when it could not be loaded (`failed`).
    var picture: PhotoPicture?
    var failed = false

    /// Width over height, kept between a tall screenshot and a panorama.
    var aspect: CGFloat {
        guard width > 0, height > 0 else { return 1 }
        return min(3, max(0.4, CGFloat(width) / CGFloat(height)))
    }
}

/// The sizes the screens ask for, as the long edge in pixels.
enum PhotoSize: Int, Sendable, CaseIterable {
    /// A row of the list, a tile of the editor, a row of the Add sheet.
    case thumb = 360
    /// The photos of the screen of one idea.
    case large = 1_200
    /// The photo viewer, which zooms.
    case full = 2_560

    /// How many of this size stay in memory.
    var kept: Int {
        switch self {
        case .thumb: 160
        case .large: 16
        case .full: 4
        }
    }
}

@MainActor
@Observable
final class IdeaPhotoCache {
    private var pictures: [PhotoSize: [String: PhotoPicture]] = [:]
    /// The photos that could not be loaded in this run, until asked again.
    private(set) var failed: Set<String> = []

    /// Where the bytes come from: `IdeasStore.photoData`.
    @ObservationIgnored private let bytes: @MainActor (String) async throws -> Data
    @ObservationIgnored private var order: [PhotoSize: [String]] = [:]
    @ObservationIgnored private var loading: [String: UUID] = [:]

    init(bytes: @escaping @MainActor (String) async throws -> Data) {
        self.bytes = bytes
    }

    /// The cache of `store`.
    convenience init(store: IdeasStore) {
        self.init(bytes: { [weak store] photoID in
            guard let store else { throw CancellationError() }
            return try await store.photoData(photoID)
        })
    }

    /// The picture of `photoID` at `size`, when it is in memory. A larger
    /// one stands in for a smaller one.
    func picture(_ photoID: String, _ size: PhotoSize) -> PhotoPicture? {
        for candidate in PhotoSize.allCases where candidate.rawValue >= size.rawValue {
            if let picture = pictures[candidate]?[photoID] { return picture }
        }
        return nil
    }

    /// The tile of `photo` at `size`.
    func tile(_ photo: PhoneIdeaPhoto, _ size: PhotoSize) -> IdeaPhotoTile {
        IdeaPhotoTile(
            id: photo.photoID, width: photo.width, height: photo.height, picture: picture(photo.photoID, size),
            failed: failed.contains(photo.photoID))
    }

    /// Loads `photoID` at `size` unless it is in memory or on its way. A
    /// failure is logged and marks the tile; a later call tries again.
    func load(_ photoID: String, _ size: PhotoSize) async {
        let key = "\(size.rawValue)/\(photoID)"
        guard picture(photoID, size) == nil, loading[key] == nil else { return }
        let read = UUID()
        loading[key] = read
        defer { if loading[key] == read { loading[key] = nil } }
        do {
            let data = try await bytes(photoID)
            let edge = size.rawValue
            let decoded = await Task.detached(priority: .userInitiated) { PhotoPicture.decode(data, edge: edge) }.value
            guard loading[key] == read else { return }
            guard let decoded else { throw IdeaPhotoError.unreadable }
            keep(decoded, photoID, size)
            failed.remove(photoID)
        } catch {
            // The tile left the screen: it loads again when it comes back.
            if Task.isCancelled || loading[key] != read { return }
            ideasLog.error("photo \(photoID, privacy: .public) cannot be shown: \(String(describing: error), privacy: .public)")
            failed.insert(photoID)
        }
    }

    func forget(_ photoID: String) {
        for size in PhotoSize.allCases {
            loading["\(size.rawValue)/\(photoID)"] = nil
            pictures[size]?[photoID] = nil
            order[size]?.removeAll { $0 == photoID }
        }
        failed.remove(photoID)
    }

    /// Puts a picture that the phone has made (a photo just added, a
    /// screenshot) in memory at once.
    func keep(_ picture: PhotoPicture, _ photoID: String, _ size: PhotoSize) {
        pictures[size, default: [:]][photoID] = picture
        var kept = order[size, default: []]
        kept.removeAll { $0 == photoID }
        kept.append(photoID)
        while kept.count > size.kept {
            pictures[size]?[kept.removeFirst()] = nil
        }
        order[size] = kept
    }
}
