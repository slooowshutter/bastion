import CoreGraphics
import Foundation
import ImageIO
import LinkPresentation
import BastionKit
import UniformTypeIdentifiers

#if canImport(UIKit)
import UIKit
#endif

// Card A1502 (CONTRACTS-15.md 5.2). What the sharing app gave the extension:
// a link, a text, photos, and maybe a title. The item providers are read one
// at a time, and each image is encoded as it comes (`IdeaPhotoEncoder`
// reads it as a thumbnail), so the extension never holds a full photo.

/// One photo of a share, encoded and ready to keep and send.
struct SharePhoto: Sendable {
    /// A UUID in lower case.
    var photoID: String
    var photo: EncodedPhoto
    /// A small picture for the card, made from `photo`.
    var thumb: ShareThumb
}

/// A small picture of a photo for the card. Two are the same when they show
/// the same photo.
struct ShareThumb: Identifiable, Equatable, @unchecked Sendable {
    /// The photo ID.
    var id: String
    /// Immutable once made; CoreGraphics images are safe to share between threads.
    var image: CGImage
    /// The size of the photo itself, for its shape on the card.
    var width: Int
    var height: Int

    static func == (lhs: ShareThumb, rhs: ShareThumb) -> Bool { lhs.id == rhs.id }

    /// From the JPEG of `photo`, its long edge at most `edge` pixels; nil
    /// when ImageIO cannot read it.
    static func of(_ photo: EncodedPhoto, id: String, edge: Int) -> ShareThumb? {
        guard let source = CGImageSourceCreateWithData(photo.data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: edge,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return ShareThumb(id: id, image: image, width: photo.width, height: photo.height)
    }
}

/// What came with a share.
struct ShareContent: Sendable {
    /// The title that the sharing app gave (`attributedTitle`, else
    /// `attributedContentText`), its first line; nil when it gave none.
    var givenTitle: String?
    /// The web link, clean (`SharedLink.clean`).
    var link: URL?
    /// A shared text, trimmed; nil when none, or when it is only the link.
    var text: String?
    var photos: [SharePhoto] = []
    /// Why the photos that could not be added failed, one entry each.
    var failedPhotos: [IdeaPhotoError] = []

    /// The long edge of a thumbnail of the card, in pixels: its height on
    /// the card at 3 pixels a point, for the widest shape it takes.
    static let thumbEdge = Int(PhoneTheme.Share.photoHeight * PhoneTheme.Share.photoWidest * 3)

    /// The title of the card before the owner touches it (5.2): the title
    /// that the app gave, else the page title, else the first line of a
    /// text, else "Shared link: <site>" or "Shared photo".
    static func title(given: String?, pageTitle: String?, text: String?, link: URL?) -> String {
        if let given = firstLine(given) { return given }
        if let page = firstLine(pageTitle) { return page }
        if let line = firstLine(text) { return line }
        if let link { return "Shared link: \(SharedLink.host(of: link))" }
        return "Shared photo"
    }

    /// The first line of `text` that holds more than spaces, trimmed.
    static func firstLine(_ text: String?) -> String? {
        text.flatMap { PhoneIdea.firstLine(of: $0) }
    }

    /// The image providers of `items`, for the count of the card before they are read.
    static func imageCount(_ items: [NSExtensionItem]) -> Int {
        let images = items.flatMap { $0.attachments ?? [] }.filter { $0.hasItemConformingToTypeIdentifier(UTType.image.identifier) }
        return min(Limits.ideaPhotosMax, images.count)
    }

    /// Reads `items` one provider at a time: each image is encoded as it
    /// comes (at most `Limits.ideaPhotosMax`), the first web link is kept
    /// clean, and the first text. `photoDone` is told after each image, so
    /// the card fills as they come.
    @MainActor
    static func read(_ items: [NSExtensionItem], photoDone: @MainActor (ShareContent) -> Void = { _ in }) async -> ShareContent {
        var content = ShareContent()
        // A link that an app gives as its text is no title.
        let titles = items.compactMap { $0.attributedTitle?.string } + items.compactMap { $0.attributedContentText?.string }
        content.givenTitle = titles.lazy.compactMap { firstLine($0) }.first { !isLinkAlone($0) }
        // A text that came as an attachment goes before the text of an item.
        var attached: [String] = []
        for provider in items.flatMap({ $0.attachments ?? [] }) {
            if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                guard content.photos.count + content.failedPhotos.count < Limits.ideaPhotosMax else { continue }
                do {
                    content.photos.append(try await photo(from: provider))
                } catch {
                    shareLog.error("a shared image could not be added: \(String(describing: error), privacy: .public)")
                    content.failedPhotos.append(error as? IdeaPhotoError ?? .unreadable)
                }
                photoDone(content)
            } else if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                guard content.link == nil else { continue }
                do {
                    let url = try await load(URL.self, from: provider)
                    if isWebLink(url) { content.link = SharedLink.clean(url) }
                } catch {
                    shareLog.error("a shared link could not be read: \(String(describing: error), privacy: .public)")
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                do {
                    attached.append(try await load(String.self, from: provider))
                } catch {
                    shareLog.error("a shared text could not be read: \(String(describing: error), privacy: .public)")
                }
            }
        }
        for raw in attached + items.compactMap({ $0.attributedContentText?.string }) {
            let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            // Many apps share a link as a text: it is the link then.
            if isLinkAlone(text), let url = URL(string: text) {
                if content.link == nil { content.link = SharedLink.clean(url) }
                continue
            }
            content.text = text
            break
        }
        return content
    }

    /// `text` is one web link and nothing else.
    static func isLinkAlone(_ text: String) -> Bool {
        guard !text.contains(where: \.isWhitespace), let url = URL(string: text) else { return false }
        return isWebLink(url)
    }

    /// How long the card waits for the title of a page (5.2).
    static let pageTitleWait: TimeInterval = 3

    /// The title of the page of `url` from `LPMetadataProvider`, within
    /// `pageTitleWait`; nil when none came in time.
    @MainActor
    static func pageTitle(of url: URL) async -> String? {
        let provider = LPMetadataProvider()
        provider.timeout = pageTitleWait
        let title: String? = await withCheckedContinuation { done in
            provider.startFetchingMetadata(for: url) { metadata, error in
                if let error {
                    // The error may hold the shared link with its query.
                    shareLog.notice("no title for the shared page: \(String(describing: error), privacy: .private)")
                }
                done.resume(returning: metadata?.title.flatMap { firstLine($0) })
            }
        }
        // The provider must live until its answer.
        withExtendedLifetime(provider) {}
        return title
    }

    /// An `http` or `https` link with a host.
    static func isWebLink(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return false }
        return url.host().map { !$0.isEmpty } ?? false
    }

    /// One image of a provider, encoded off the main thread: its file when
    /// the provider has one (read as a thumbnail, never whole), else the
    /// image object (a screenshot from its editor).
    @MainActor
    private static func photo(from provider: NSItemProvider) async throws -> SharePhoto {
        let encoded: EncodedPhoto
        do {
            encoded = try await withCheckedThrowingContinuation { (done: CheckedContinuation<EncodedPhoto, any Error>) in
                _ = provider.loadFileRepresentation(forTypeIdentifier: UTType.image.identifier) { url, error in
                    // The file lives only during this call.
                    guard let url else {
                        done.resume(throwing: error ?? IdeaPhotoError.unreadable)
                        return
                    }
                    done.resume(with: Result { try IdeaPhotoEncoder.encode(try Data(contentsOf: url, options: .mappedIfSafe)) })
                }
            }
        } catch let error as IdeaPhotoError {
            throw error
        } catch {
            #if canImport(UIKit)
            shareLog.notice("no file for a shared image, its object instead: \(String(describing: error), privacy: .public)")
            encoded = try await imageObject(from: provider)
            #else
            throw error
            #endif
        }
        let photoID = BastionID.make()
        guard let thumb = ShareThumb.of(encoded, id: photoID, edge: thumbEdge) else { throw IdeaPhotoError.unreadable }
        return SharePhoto(photoID: photoID, photo: encoded, thumb: thumb)
    }

    #if canImport(UIKit)
    @MainActor
    private static func imageObject(from provider: NSItemProvider) async throws -> EncodedPhoto {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<EncodedPhoto, any Error>) in
            _ = provider.loadObject(ofClass: UIImage.self) { object, error in
                guard let image = (object as? UIImage)?.cgImage else {
                    done.resume(throwing: error ?? IdeaPhotoError.unreadable)
                    return
                }
                done.resume(with: Result { try IdeaPhotoEncoder.encode(image) })
            }
        }
    }
    #endif

    @MainActor
    private static func load<T: _ObjectiveCBridgeable & Sendable>(_ type: T.Type, from provider: NSItemProvider) async throws -> T
    where T._ObjectiveCType: NSItemProviderReading {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<T, any Error>) in
            _ = provider.loadObject(ofClass: type) { object, error in
                if let object {
                    done.resume(returning: object)
                } else {
                    done.resume(throwing: error ?? CocoaError(.fileReadCorruptFile))
                }
            }
        }
    }
}
