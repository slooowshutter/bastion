#if os(macOS)
import CoreGraphics
import Foundation
import ImageIO
import SwiftUI

// Card A1502 (CONTRACTS-15.md 5.5). The pictures of the share card, drawn on
// the Mac by `PhoneShots`: a link, three photos, a text, Saving, Saved, and
// an idea kept on the phone (with a host, and with none).

/// One picture of the share card.
public enum ShareCardShot: String, CaseIterable, Sendable {
    case link = "share-link"
    case photos = "share-photos"
    case text = "share-text"
    case saving = "share-saving"
    case saved = "share-saved"
    case kept = "share-kept"
    case keptNoHost = "share-kept-no-host"

    /// The card on its sheet as PNG data, at the size and scale of `PhoneSnapshot`.
    @MainActor public func png() throws -> Data {
        let (values, note) = try sample()
        return try PhoneSnapshot.png(drawing: ShareCardPicture(values: values, note: note))
    }

    @MainActor private func sample() throws -> (ShareCardValues, String) {
        switch self {
        case .link: (ShareCardSample.link, "")
        case .photos: (try ShareCardSample.photos(), "")
        case .text: (ShareCardSample.text, "")
        case .saving: (ShareCardSample.link.in(.saving), ShareCardSample.linkNote)
        case .saved: (ShareCardSample.link.in(.saved), ShareCardSample.linkNote)
        case .kept: (try ShareCardSample.photos().in(.keptForLater), ShareCardSample.photosNote)
        case .keptNoHost:
            (
                ShareCardValues(
                    host: "", hostColor: "", text: ShareCardSample.text.text, title: ShareCardSample.text.title, phase: .keptNoHost),
                ""
            )
        }
    }
}

/// The sample shares of the pictures.
@MainActor
enum ShareCardSample {
    static let link = ShareCardValues(
        host: "charlot", hostColor: "#4ade80",
        link: ShareLinkValues(
            pageTitle: "GitHub - openai/codex: Lightweight coding agent that runs in your terminal", site: "github.com",
            url: "https://github.com/openai/codex"),
        title: "GitHub - openai/codex: Lightweight coding agent that runs in your terminal")

    static let linkNote = "Compare its approval prompts with ours. Could Bastion run it as a second agent in a workspace?"

    static let text = ShareCardValues(
        host: "charlot", hostColor: "#4ade80",
        text: """
            Weekly digest of what every agent shipped
            Each Monday morning, one page per workspace: the branches merged, the questions still open, and the time \
            each agent spent waiting on me. Sent to the phone as one notification, read in two minutes.
            """,
        title: "Weekly digest of what every agent shipped")

    static let photosNote = "The Ideas tab is the clearest. Use its rows for the list on the Mac."

    /// Three screenshots of Bastion, as the owner would share them from Photos.
    static func photos() throws -> ShareCardValues {
        let screens: [PhoneScreen] = [.workspaces, .chat, .ideas]
        let thumbs = try screens.map { screen -> ShareThumb in
            let png = try PhoneSnapshot.png(of: screen)
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: ShareContent.thumbEdge,
            ]
            guard let source = CGImageSourceCreateWithData(png as CFData, nil),
                let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
            else { throw PhoneSnapshot.Failed(description: "the screenshot of \(screen.rawValue) did not read back") }
            let width = Int(PhoneSnapshot.points.width * PhoneSnapshot.scale)
            let height = Int(PhoneSnapshot.points.height * PhoneSnapshot.scale)
            return ShareThumb(id: screen.rawValue, image: image, width: width, height: height)
        }
        return ShareCardValues(
            host: "charlot", hostColor: "#4ade80", photos: thumbs, title: ShareContent.title(given: nil, pageTitle: nil, text: nil, link: nil))
    }
}

extension ShareCardValues {
    fileprivate func `in`(_ phase: ShareCardPhase) -> ShareCardValues {
        var values = self
        values.phase = phase
        return values
    }
}
#endif
